"""Tells the people above a rep what the rep just recorded. For information only.

Recipients: the rep's region manager, the accounts manager and the general
manager. Collections and customer visits are announced by alex_app.notices;
this covers the rest: expenses, orders, invoices, goods requests, new customers
and goods movements. Server Scripts (see install) call notify(), and a
background job does the work after the document is saved, so it can neither
slow the rep down nor stop the document.
"""
import frappe
from frappe.utils import flt, fmt_money, formatdate

ABOVE = ("WF - Accounts Manager", "WF - General Manager")
DRAFT = "مسودة"
# Announced once, when the rep sends it: a draft is still being written.
SENT = {"Sales Order": "طلبية جديدة", "Sales Invoice": "فاتورة جديدة",
        "Material Request": "طلب بضاعة", "Customer": "عميل جديد"}
SUBMITTED = ("Expense Claim", "Stock Entry")


# ─── Wording and choice of people (no database) ──────────────────────────────
def subject(what, person, detail):
    return " • ".join(p for p in (what, person, detail) if p)


def readers(managers, office, actors, silent):
    """Everyone above the rep once, without those already told it is their turn."""
    return [u for u in dict.fromkeys([*managers, *office]) if u and u not in actors and u not in silent]


# ─── Messages ────────────────────────────────────────────────────────────────
def _money(amount, company):
    currency = frappe.get_cached_value("Company", company, "default_currency")
    return f"{fmt_money(amount, precision=2)} {frappe.db.get_value('Currency', currency, 'symbol') or currency}"


def _expense(doc):
    kinds = "، ".join(dict.fromkeys(r.expense_type for r in doc.expenses))
    log = doc.get("vehicle_log") and frappe.db.get_value(
        "Vehicle Log", doc.vehicle_log, ["license_plate", "odometer"], as_dict=True)
    return "مصروف", f"{kinds} {_money(doc.total_sanctioned_amount, doc.company)}", [
        f"السيارة: {log.license_plate}" if log else "",
        f"العداد: {log.odometer}" if log and log.odometer else "",
        f"الخزينة: {doc.mode_of_payment}" if doc.get("mode_of_payment") else "",
        f"ملاحظات: {doc.remark}" if doc.get("remark") else ""]


def _goods(doc, car):
    from red_app.custody_notices import item_list

    rows = [r.as_dict() for r in doc.items]
    received = car and all(r.get("t_warehouse") == car for r in rows)
    return "استلام بضاعة" if received else "حركة بضاعة", item_list(rows, 2), [f"الأصناف: {item_list(rows, 15)}"]


def _sent(doc):
    from red_app.custody_notices import item_list

    what = SENT[doc.doctype]
    if doc.doctype == "Customer":
        return what, doc.customer_name, [f"المنطقة: {doc.territory}" if doc.territory else ""]
    rows = [r.as_dict() for r in doc.items]
    items = f"الأصناف: {item_list(rows, 15)}"
    if doc.doctype == "Material Request":
        return what, item_list(rows, 2), [items]
    if doc.get("is_return"):
        what = "مرتجع مبيعات"
    return what, _money(abs(flt(doc.base_grand_total)), doc.company), [f"العميل: {doc.customer_name or doc.customer}", items]


def plan(doc):
    """(subject, body, users), or None when a rep did not record this."""
    from red_app.field_delivery import _actors
    from red_app.mobile_notifications import _user_in_company, manager_users

    rep = frappe.db.get_value("Sales Person", {"custom_user": doc.owner, "enabled": 1},
                              ["name", "custom_car_warehouse"], as_dict=True)
    if not rep:
        return None
    if doc.doctype == "Expense Claim":
        what, detail, lines = _expense(doc)
    elif doc.doctype == "Stock Entry":
        what, detail, lines = _goods(doc, rep.custom_car_warehouse)
    else:
        what, detail, lines = _sent(doc)
    date = doc.get("posting_date") or doc.get("transaction_date") or doc.creation
    body = " — ".join(p for p in (*lines, f"التاريخ: {formatdate(date, 'dd-MM-yyyy')}", doc.name) if p)
    office = [u for u in frappe.get_all("Has Role", {"parenttype": "User", "role": ["in", ABOVE]}, pluck="parent")
              if _user_in_company(u, doc.get("company"))]
    actors = _actors(doc, doc.get("workflow_state")) if doc.doctype in SENT else set()
    users = [u for u in readers(manager_users(doc.owner), office, actors, {doc.owner, "Administrator", "Guest"})
             if frappe.db.get_value("User", u, "enabled")]
    return subject(what, rep.name, detail), body, users


# ─── Delivery ────────────────────────────────────────────────────────────────
@frappe.whitelist()
def notify(doctype, name):
    if not frappe.flags.in_safe_exec:
        frappe.throw("هذه الدالة مخصصة لأتمتة النظام", frappe.PermissionError)
    if doctype not in SENT and doctype not in SUBMITTED:
        return
    try:
        frappe.enqueue("red_app.rep_activity.deliver", queue="short", enqueue_after_commit=True,
                       doctype=doctype, name=name)
    except Exception:
        frappe.log_error(title="Rep activity notice failed", message=f"{doctype} {name}\n{frappe.get_traceback()}")


def deliver(doctype, name):
    from red_app.field_delivery import digest

    if not frappe.db.exists(doctype, name):
        return
    doc = frappe.get_doc(doctype, name)
    message = plan(doc)
    if not message:
        return
    title, body, users = message
    for user in users:
        key = digest("rep-activity", doctype, name, user)
        if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
            continue
        # Linking a workflow document here would subscribe the reader to every
        # later change of it (field_delivery.dispatch), so the text says it all.
        opens = doctype == "Expense Claim" and frappe.has_permission(doctype, "read", doc=doc, user=user)
        frappe.get_doc({
            "doctype": "Notification Log", "type": "Alert", "for_user": user, "subject": title,
            "email_content": body, "custom_delivery_key": key, "custom_field_pending": 0,
            "document_type": doctype if opens else None, "document_name": name if opens else None,
        }).insert(ignore_permissions=True)


def scripts():
    """{Server Script name: (doctype, event, code)}"""
    call = 'frappe.call("red_app.rep_activity.notify", doctype=doc.doctype, name=doc.name)'
    sent = (f'before = doc.get_doc_before_save()\nif doc.get("workflow_state") not in (None, "", "{DRAFT}") and (\n'
            f'    not before or before.get("workflow_state") in (None, "", "{DRAFT}")\n):\n    {call}')
    result = {f"Rep activity - {d} - After Submit": (d, "After Submit", call) for d in SUBMITTED}
    result.update({f"Rep activity - {d} - Sent": (d, "After Save", sent) for d in SENT})
    return result


def install():
    """Creates the Server Scripts. Disabling them in ERPNext stops the notices."""
    for name, (doctype, event, code) in scripts().items():
        if not frappe.db.exists("Server Script", name):
            frappe.get_doc({"doctype": "Server Script", "name": name, "script_type": "DocType Event",
                            "reference_doctype": doctype, "doctype_event": event, "disabled": 0,
                            "script": code}).insert(ignore_permissions=True)
