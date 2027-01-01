"""An invoice from the mobile app with the money the customer pays for it on the spot: ERPNext's own «Include Payment».

The payment is part of the invoice, so it goes through the approvals with it, enters the treasury when the invoice is
approved, and a rejected invoice leaves nothing behind."""

import frappe
from frappe.utils import cint, flt, nowdate

from red_app.field_operations import create, field_user


@frappe.whitelist(methods=["POST"])
def save(payload, key, receipt):
    data, money = frappe.parse_json(payload), frappe.parse_json(receipt)
    if not isinstance(data, dict) or not isinstance(money, dict):
        frappe.throw("بيانات غير صحيحة")
    if cint(data.get("is_return")):
        frappe.throw("لا يُسجَّل تحصيل مع فاتورة مرتجع")
    if frappe.db.exists("Sales Invoice", {"custom_field_request_key": key}):
        return create("Sales Invoice", payload, key)  # The answer was lost on the way.
    amount = flt(money.get("amount"), 2)
    if not 0 < amount < float("inf"):
        frappe.throw("اكتب المبلغ المحصّل")
    company = check_treasury(money)
    if data.get("company") and data["company"] != company:
        frappe.throw("الخزنة لا تتبع شركة الفاتورة")
    data.update(
        company=company, is_pos=1, payments=[{"mode_of_payment": money["mode_of_payment"], "amount": amount}],
        due_date=due_date(data, company), allocate_advances_automatically=0,
    )
    # A paid invoice carries no instalments; what is left is due on the last of them.
    data.pop("payment_terms_template", None)
    data.pop("advances", None)
    made = create("Sales Invoice", frappe.as_json(data), key)

    invoice = frappe.get_doc("Sales Invoice", made["name"])
    total = flt(invoice.rounded_total or invoice.grand_total, 2)
    if cint(money.get("full")) and 0 < abs(total - amount) <= 1:
        # The phone adds the prices up without the rounding of the server.
        invoice.payments[0].amount = total
        invoice.save()
    elif amount - total >= 0.01:
        frappe.throw(f"المبلغ المحصّل أكبر من إجمالي الفاتورة ({total:,.2f}). عدّل المبلغ.")
    return made


def check_treasury(money):
    """The company of the treasury, when it is one of the user's and the money would really go to it."""
    account, mode = money.get("paid_to"), money.get("mode_of_payment")
    if not (isinstance(account, str) and account and isinstance(mode, str) and mode):
        frappe.throw("اختر الخزنة وطريقة الدفع")
    name = frappe.db.get_value("Treasury", {"account": account, "mode_of_payment": mode, "is_group": 0}, "name")
    if not name:
        frappe.throw("خزنة غير صالحة")
    box = frappe.get_doc("Treasury", name)
    box.check_permission("read")
    user = frappe.session.user
    if field_user(user):
        employee = frappe.db.get_value("Employee", {"user_id": user, "status": "Active"})
        if not (employee and any(r.employee == employee for r in box.get("linked_employees", []))
                or any(r.user == user for r in box.get("allowed_users", []))):
            frappe.throw("الخزنة غير مخصصة لك", frappe.PermissionError)
    # ERPNext takes the account from the mode of payment, not from the treasury.
    if frappe.db.get_value("Mode of Payment Account", {"parent": mode, "company": box.company}, "default_account") != account:
        frappe.throw("حساب طريقة الدفع لا يطابق حساب الخزنة. راجع الإدارة")
    return box.company


def due_date(data, company):
    from erpnext.accounts.party import get_due_date, get_due_date_from_template

    if data.get("payment_terms_template"):
        return str(get_due_date_from_template(data["payment_terms_template"], nowdate(), None))
    return str(get_due_date(nowdate(), "Customer", data.get("customer"), company) or nowdate())
