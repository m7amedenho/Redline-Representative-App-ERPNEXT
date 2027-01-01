"""Daily push reminder to each field rep about invoices due in two days.

Uses field_operations.due() as the rep themself, so a rep is told only about
invoices they already see in the app. One notification per customer and due
date, created as a Notification Log (shown in the app inbox) and pushed by
red_app.fcm. custom_delivery_key makes a re-run on the same day a no-op.
"""
import hashlib

import frappe
from frappe.utils import add_days, flt, getdate, today

DAYS_AHEAD = 2


def _reps():
    users = frappe.get_all("Sales Person", filters={"enabled": 1, "is_group": 0, "custom_user": ["is", "set"]},
                           pluck="custom_user")
    return sorted({u for u in users if frappe.db.get_value("User", u, "enabled")
                   and frappe.db.exists("Employee", {"user_id": u, "status": "Active"})})


def _due_rows_for(user, target):
    from red_app.field_operations import due

    original = frappe.session.user
    try:
        frappe.set_user(user)
        rows = due()
    except Exception:
        frappe.log_error(title="Due reminder: list failed", message=f"user {user}")
        return []
    finally:
        frappe.set_user(original)
    return [r for r in rows if r.get("dueDate") and getdate(r["dueDate"]) == target]


def _group(rows):
    groups = {}
    for r in rows:
        groups.setdefault(r["customer"], []).append(r)
    return groups


def _message(rows, target):
    label = rows[0].get("customerLabel") or rows[0]["customer"]
    total = sum(flt(r.get("outstandingAmount")) for r in rows)
    date = target.strftime("%Y-%m-%d")
    title = f"استحقاق بعد يومين - {label}"
    if len(rows) == 1:
        body = f"فاتورة {rows[0]['name']} | المستحق {total:,.2f} ج.م | تاريخ الاستحقاق {date}"
    else:
        body = f"{len(rows)} فواتير | إجمالي المستحق {total:,.2f} ج.م | تاريخ الاستحقاق {date}"
    return title, body


def send_due_reminders(days_ahead=DAYS_AHEAD, dry_run=False):
    target = getdate(add_days(today(), int(days_ahead)))
    planned = []
    for user in _reps():
        for customer, rows in _group(_due_rows_for(user, target)).items():
            key = hashlib.sha256(f"due|{user}|{customer}|{target}".encode()).hexdigest()
            if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
                continue
            title, body = _message(rows, target)
            single = rows[0] if len(rows) == 1 and not rows[0].get("summaryOnly") else None
            planned.append({"user": user, "title": title, "body": body})
            if dry_run:
                continue
            frappe.get_doc({
                "doctype": "Notification Log",
                "subject": title,
                "email_content": body,
                "type": "Alert",
                "for_user": user,
                "document_type": "Sales Invoice" if single else None,
                "document_name": single["name"] if single else None,
                "custom_delivery_key": key,
            }).insert(ignore_permissions=True)
    if not dry_run:
        frappe.db.commit()
    return planned
