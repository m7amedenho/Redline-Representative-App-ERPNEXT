"""Site-isolated Firebase delivery from Notification Log, after commit."""
import hashlib
import os
import frappe
from frappe.utils import strip_html
import firebase_admin
from firebase_admin import credentials, messaging


def init_firebase():
    name = hashlib.sha256(frappe.local.site.encode()).hexdigest()[:24]
    try:
        return firebase_admin.get_app(name)
    except ValueError:
        path = frappe.conf.get("firebase_service_account_path")
        if not path or not os.path.isfile(path):
            frappe.throw("Firebase service account is not configured for this site")
        return firebase_admin.initialize_app(credentials.Certificate(path), name=name)


@frappe.whitelist(methods=["POST"])
def register_device(token):
    if frappe.session.user == "Guest" or not isinstance(token, str) or not 20 <= len(token) <= 4096:
        frappe.throw("بيانات تسجيل الإشعارات غير صالحة", frappe.PermissionError)
    key = hashlib.sha256(token.encode()).hexdigest()
    if frappe.db.exists("Mobile Push Device", key):
        frappe.db.set_value("Mobile Push Device", key, {"user": frappe.session.user, "token": token})
    else:
        try:
            frappe.get_doc({"doctype": "Mobile Push Device", "name": key,
                "user": frappe.session.user, "token": token}).insert(ignore_permissions=True)
        except frappe.DuplicateEntryError:
            # Two concurrent registrations of the same token: the other one won.
            frappe.db.set_value("Mobile Push Device", key, {"user": frappe.session.user, "token": token})
    return {"registered": True}


@frappe.whitelist(methods=["POST"])
def unregister_device(token):
    key = hashlib.sha256(str(token).encode()).hexdigest()
    frappe.db.delete("Mobile Push Device", {"name": key, "user": frappe.session.user})
    if frappe.db.get_value("User", frappe.session.user, "custom_fcm_token") == token:
        frappe.db.set_value("User", frappe.session.user, "custom_fcm_token", None)
    return {"unregistered": True}


def send_notification(user, title, body, doctype=None, docname=None, create_notification_log=True):
    # Internal helper, not a public send-to-arbitrary-user RPC.
    if create_notification_log:
        return frappe.get_doc({"doctype": "Notification Log", "subject": str(title),
            "email_content": str(body), "type": "Alert", "document_type": doctype,
            "document_name": docname, "for_user": user}).insert(ignore_permissions=True).name
    return _send(user, title, body, doctype, docname)


def on_notification_log_inserted(doc, method=None):
    if not doc.for_user or doc.for_user in ("Guest", "Administrator") or doc.from_user == doc.for_user:
        return
    # Frappe's workflow engine and legacy scripts may also create logs for
    # every intermediate action. Mobile workflow delivery uses one scoped log
    # per recipient, marked with custom_delivery_key by mobile_notifications.
    if doc.document_type in {"Sales Order", "Sales Invoice", "Customer", "Material Request"}:
        # What a person sent to this user by name is no such log.
        if not doc.get("custom_delivery_key") and doc.type not in ("Mention", "Assignment", "Share"):
            return
    frappe.enqueue("red_app.fcm.deliver_log", notification_name=doc.name,
                   enqueue_after_commit=True, job_id="push-" + doc.name, deduplicate=True)


WORKFLOW_DOCTYPES = {"Sales Order", "Sales Invoice", "Customer", "Material Request"}


ENDED = ("معتمد", "مرفوض", "تم النقل")


def push_title(subject, doctype=None):
    """The app shows any title holding " • " silently, below the other alerts.

    That suits the step by step updates of a document in approval. Its end and
    everything else must appear on the phone screen, so its title goes without the mark.
    """
    if (doctype in WORKFLOW_DOCTYPES and not subject.startswith(ENDED)) or subject.startswith(("عليك الدور", "مطلوب تعديل منك")):
        return subject
    return subject.replace(" • ", " - ")


def deliver_log(notification_name):
    doc = frappe.get_doc("Notification Log", notification_name)
    title = strip_html(doc.subject or "إشعار جديد").strip()
    body = strip_html(doc.email_content or title).strip()
    return _send(doc.for_user, push_title(title, doc.document_type), body, doc.document_type, doc.document_name, doc.name)


def _send(user, title, body, doctype=None, docname=None, event_id=None):
    if not frappe.db.get_value("User", user, "enabled"):
        return
    tokens = set()
    if frappe.db.exists("DocType", "Mobile Push Device"):
        tokens.update(frappe.get_all("Mobile Push Device", filters={"user": user}, pluck="token"))
    legacy = frappe.db.get_value("User", user, "custom_fcm_token")
    if legacy:
        tokens.add(legacy)
    if not tokens:
        return
    # The long dash is not wanted in any notice, whoever wrote it.
    title, body = str(title).replace("—", "-"), str(body).replace("—", "-")
    app = init_firebase()
    data = {"site": frappe.utils.get_url(), "user": user}
    if doctype and docname:
        data.update(doctype=str(doctype), name=str(docname))
    if event_id:
        data["event_id"] = event_id
        data["notification_log"] = event_id  # Lets the app mark this very notice as read.
    for token in tokens:
        try:
            message = messaging.Message(
                token=token,
                notification=messaging.Notification(title=str(title), body=str(body)),
                data=data,
                android=messaging.AndroidConfig(
                    notification=messaging.AndroidNotification(
                        tag=event_id,
                        icon="ic_notification",
                        channel_id=("redline_action" if title.startswith(("عليك الدور","مطلوب تعديل منك"))
                                    else "redline_info" if " • " in title else "redline_updates_v2"),
                    )
                ),
            )
            messaging.send(message, app=app)
        except messaging.UnregisteredError:
            if frappe.db.exists("DocType", "Mobile Push Device"):
                frappe.db.delete("Mobile Push Device", {"token": token})
            if legacy == token:
                frappe.db.set_value("User", user, "custom_fcm_token", None)
        except Exception as exc:
            frappe.log_error(title="Push delivery failed", message=f"Notification {event_id}: {type(exc).__name__}")
            raise


def install():
    if not frappe.db.exists("DocType", "Mobile Push Device"):
        frappe.get_doc({"doctype": "DocType", "name": "Mobile Push Device",
            "module": "Red App", "custom": 1, "autoname": "prompt",
            "fields": [
                {"fieldname": "user", "label": "User", "fieldtype": "Link", "options": "User", "reqd": 1},
                {"fieldname": "token", "label": "Token", "fieldtype": "Small Text", "reqd": 1}],
            "permissions": [{"role": "System Manager", "read": 1, "write": 1, "create": 1, "delete": 1}]
        }).insert(ignore_permissions=True)
