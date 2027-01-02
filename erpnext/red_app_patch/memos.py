"""Memos of the field team, kept as ERPNext Issues.

A new one reaches the region manager of whoever wrote it, when there is one, and the general manager. The writer may
pass over the region manager: then the memo is neither sent nor shown to any region manager.
"""
import hashlib

import frappe

SKIP, WRITER = "custom_skip_region_manager", "custom_writer"
GENERAL = "WF - General Manager"
REGION = {"WF - Region Manager", "Region Manager"}
# Whoever holds one of these sees every memo, whatever else he holds.
ABOVE = {GENERAL, "WF - Accounts Manager", "System Manager"}


def installed():
    """The code is shared by several sites; it works only on those where install() has added the fields."""
    return frappe.get_meta("Issue").has_field(SKIP)


def fill_names(doc, method=None):
    """The names beside the codes, so that the lists and the phone show people and not codes."""
    if not installed():
        return
    doc.customer_name = frappe.db.get_value("Customer", doc.customer, "customer_name") if doc.get("customer") else None
    if not doc.get(WRITER):
        owner = doc.get("owner") or frappe.session.user
        doc.set(WRITER, frappe.db.get_value("User", owner, "full_name") or owner)


def added(doc, method=None):
    if not installed():
        return
    frappe.enqueue("red_app.memos.tell", queue="short", enqueue_after_commit=True,
                   job_id="memo-" + doc.name, deduplicate=True, memo=doc.name)


def recipients(writer, managers, general, skipped):
    return sorted((set(general) | (set() if skipped else set(managers))) - {writer, "Administrator", "Guest", None, ""})


def wording(writer, customer, subject):
    about = f" بخصوص العميل {customer}" if customer else ""
    return f"مذكرة جديدة من {writer}{about}: {subject}".replace("—", "-")[:140]


def tell(memo):
    from red_app.mobile_notifications import manager_users

    if not frappe.db.exists("Issue", memo):
        return
    doc = frappe.get_doc("Issue", memo)
    general = frappe.get_all("Has Role", filters={"parenttype": "User", "role": GENERAL}, pluck="parent")
    subject = wording(doc.get(WRITER) or doc.owner, doc.get("customer_name"), doc.subject)
    for user in recipients(doc.owner, manager_users(doc.owner), general, doc.get(SKIP)):
        if not frappe.db.get_value("User", user, "enabled") or not frappe.has_permission("Issue", "read", doc, user=user):
            continue
        key = hashlib.sha256(f"memo|{memo}|{user}".encode()).hexdigest()
        if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
            continue
        frappe.get_doc({"doctype": "Notification Log", "subject": subject, "type": "Alert", "for_user": user,
                        "from_user": doc.owner, "document_type": "Issue", "document_name": doc.name,
                        "custom_delivery_key": key}).insert(ignore_permissions=True)


def kept_from(user):
    roles = set(frappe.get_roles(user))
    return bool(roles & REGION) and not roles & ABOVE


def query(user=None, doctype=None):
    user = user or frappe.session.user
    if not kept_from(user) or not installed():
        return ""
    return f"(ifnull(`tabIssue`.`{SKIP}`, 0) = 0 or `tabIssue`.`owner` = {frappe.db.escape(user)})"


def has_permission(doc, ptype=None, user=None, **kwargs):
    """It can only take access away, never grant it."""
    user = user or frappe.session.user
    if not doc or isinstance(doc, str) or not doc.get(SKIP) or doc.get("owner") == user:
        return True
    return not kept_from(user)


def install():
    from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

    fields = [
        {"fieldname": SKIP, "fieldtype": "Check", "label": "تجاوز مدير المنطقة", "insert_after": "customer",
         "description": "لا تُرسل المذكرة إلى مدير المنطقة ولا تظهر له."},
        {"fieldname": WRITER, "fieldtype": "Data", "label": "صاحب المذكرة", "insert_after": SKIP,
         "read_only": 1, "no_copy": 1},
    ]
    new = [f for f in fields if not frappe.db.exists("Custom Field", {"dt": "Issue", "fieldname": f["fieldname"]})]
    if new:
        create_custom_fields({"Issue": new}, ignore_validate=True)
    frappe.clear_cache(doctype="Issue")
    for name in frappe.get_all("Issue", pluck="name", limit_page_length=0):
        doc = frappe.get_doc("Issue", name)
        fill_names(doc)
        frappe.db.set_value("Issue", name, {"customer_name": doc.customer_name, WRITER: doc.get(WRITER)},
                            update_modified=False)
