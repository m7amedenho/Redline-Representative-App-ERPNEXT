"""A comment on a document reaches the people of that document, in the bell and on the phone.

ERPNext itself tells only those named with @. Here also: who made the document, the manager of that rep, the rep of a
customer's line, and everybody who commented before. Never the writer, never somebody already named with @, and never
anybody who may not read the document.

On any other kind of document: who made it and everybody who commented before. The owner of an Issue is told by
red_app.issue_notifications, so here only the others who commented on it.
"""
import hashlib
import re

import frappe
from frappe.utils import strip_html

LABELS = {
    "Sales Invoice": "فاتورة المبيعات",
    "Sales Order": "طلبية المبيعات",
    "Material Request": "طلب المواد",
    "Customer": "العميل",
    "Customer Visit": "زيارة العميل",
    "Payment Entry": "التحصيل",
    "Expense Claim": "المصروف",
}
NOBODY = {None, "", "Guest"}


def comment_added(doc, method=None):
    if doc.get("comment_type") != "Comment" or not doc.get("reference_doctype") or not doc.get("reference_name"):
        return
    frappe.enqueue("red_app.comment_notices.tell", queue="short", enqueue_after_commit=True,
                   job_id="comment-" + doc.name, deduplicate=True, comment=doc.name)


def mentioned(content):
    return set(re.findall(r'data-id="([^"]+)"', content or ""))


def recipients(owner, before, managers, line_rep, writer, named):
    # What was brought in by an import belongs to Administrator, who hears only of what he wrote on himself.
    people = {user for user in (owner, line_rep, *managers) if user != "Administrator"}
    return sorted((people | set(before)) - NOBODY - {writer} - set(named))


def wording(writer, label, name, party, content):
    text = " ".join(strip_html(content or "").replace("—", "-").split())
    if len(text) > 140:
        text = text[:139].rstrip() + "…"
    about = f"{label} {name}" + (f" ({party})" if party and party != name else "")
    return f"تعليق من {writer} على {about}: {text}"


def _line_rep(doc):
    """The rep of the customer's line: most customers were brought in by the office."""
    if doc.doctype != "Customer" or not doc.get("territory"):
        return None
    person = frappe.db.get_value("Territory", doc.territory, "custom_sales_person")
    return frappe.db.get_value("Sales Person", person, "custom_user") if person else None


def tell(comment):
    from red_app.mobile_notifications import manager_users

    row = frappe.db.get_value("Comment", comment,
                              ["reference_doctype", "reference_name", "content", "owner"], as_dict=True)
    if not row or not frappe.db.exists(row.reference_doctype, row.reference_name):
        return  # Taken back meanwhile.
    doc = frappe.get_doc(row.reference_doctype, row.reference_name)
    before = frappe.get_all("Comment", filters={"reference_doctype": doc.doctype, "reference_name": doc.name,
                            "comment_type": "Comment", "name": ["!=", comment]}, pluck="owner")
    owner, rep, managers, told = doc.owner, None, set(), mentioned(row.content)
    if doc.doctype in LABELS:
        rep = _line_rep(doc)
        managers = set(manager_users(owner)) | (set(manager_users(rep)) if rep else set())
    elif doc.doctype == "Issue":
        told |= {doc.owner, doc.get("raised_by")}
    writer = frappe.db.get_value("User", row.owner, "full_name") or row.owner
    party = doc.get("customer_name") or doc.get("party_name") or doc.get("employee_name")
    subject = wording(writer, LABELS.get(doc.doctype) or frappe._(doc.doctype, "ar"), doc.name, party, row.content)
    for user in recipients(owner, before, managers, rep, row.owner, told):
        if not frappe.db.get_value("User", user, "enabled") or not frappe.has_permission(doc.doctype, "read", doc, user=user):
            continue
        key = hashlib.sha256(f"comment|{comment}|{user}".encode()).hexdigest()
        if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
            continue
        frappe.get_doc({"doctype": "Notification Log", "subject": subject, "type": "Alert", "for_user": user,
                        "from_user": row.owner, "document_type": doc.doctype, "document_name": doc.name,
                        "custom_delivery_key": key}).insert(ignore_permissions=True)
