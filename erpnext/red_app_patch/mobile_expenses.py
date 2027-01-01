"""Atomic mobile expense + payment; no intermediate commits or external sends."""
import hashlib
import json
import math
import re

import frappe
from frappe.utils import flt, getdate


@frappe.whitelist(methods=["POST"])
def record_expense(payload):
    data = frappe.parse_json(payload)
    if not isinstance(data, dict):
        frappe.throw("بيانات المصروف غير صالحة")
    user = frappe.session.user
    roles = set(frappe.get_roles(user))
    if user == "Guest" or not roles.intersection({"WF - Sales Rep", "Field Sales Rep", "Region Manager", "WF - Region Manager", "WF - General Manager", "System Manager"}):
        frappe.throw("ليس لديك صلاحية تسجيل مصروف من التطبيق", frappe.PermissionError)
    key = str(data.get("requestId", ""))
    if not re.fullmatch(r"[a-f0-9]{48}", key):
        frappe.throw("رقم طلب المصروف غير صالح؛ حدّث التطبيق")
    digest = hashlib.sha256(json.dumps(data, sort_keys=True, ensure_ascii=False).encode()).hexdigest()
    existing = frappe.db.get_value("Expense Claim", {"custom_mobile_request_id": key}, ["name", "owner", "custom_mobile_request_hash", "docstatus"], as_dict=True)
    if existing:
        if existing.owner != user or existing.custom_mobile_request_hash != digest:
            frappe.throw("رقم الطلب مستخدم لعملية أخرى", frappe.PermissionError)
        return _confirmed_result(existing.name)
    if frappe.db.exists("Workflow", {"document_type": ["in", ["Expense Claim", "Vehicle Log", "Payment Entry"]], "is_active": 1}):
        frappe.throw("يوجد مسار موافقات للمصروف أو الدفع؛ يجب مراجعته قبل استخدام التسجيل المباشر")

    employee = frappe.db.get_value("Employee", {"user_id": user, "status": "Active"}, ["name", "company"], as_dict=True)
    if not employee:
        frappe.throw("لا يوجد موظف نشط مرتبط بحسابك؛ راجع الإدارة")
    sales_person = frappe.db.get_value("Sales Person", {"custom_user": user, "enabled": 1}, "name")
    if not sales_person:
        frappe.throw("لا يوجد مندوب مرتبط بحسابك؛ راجع الإدارة")
    if frappe.db.get_value("Sales Person", sales_person, "is_group"):
        if not roles.intersection({"Region Manager","WF - Region Manager","WF - General Manager","System Manager"}):
            frappe.throw("سجل المندوب تجميعي. راجع الإدارة")
        sales_person = None
    company = frappe.get_cached_doc("Company", employee.company)
    amount = flt(data.get("amount"))
    if not math.isfinite(amount) or amount <= 0:
        frappe.throw("قيمة المصروف يجب أن تكون أكبر من صفر")
    expense_date = getdate(data.get("expenseDate"))
    if expense_date > getdate():
        frappe.throw("تاريخ المصروف لا يمكن أن يكون في المستقبل")
    if not company.cost_center or not company.default_payable_account:
        frappe.throw("أكمل مركز التكلفة وحساب الدائنين في إعدادات الشركة")
    treasury_name = frappe.db.get_value("Treasury", {
        "account": data.get("account"), "company": employee.company,
        "mode_of_payment": data.get("modeOfPayment"), "is_group": 0,
    }, "name")
    if not treasury_name:
        frappe.throw("الخزينة أو طريقة الدفع غير مرتبطة بشركة الموظف")
    treasury = frappe.get_doc("Treasury", treasury_name)
    treasury.check_permission("read")
    if not (roles.intersection({"System Manager", "WF - General Manager"}) or
            any(r.employee == employee.name for r in treasury.get("linked_employees", [])) or
            any(r.user == user for r in treasury.get("allowed_users", []))):
        frappe.throw("هذه الخزينة غير مخصصة لك", frappe.PermissionError)
    account = frappe.get_cached_doc("Account", treasury.account)
    if account.is_group or account.disabled or account.company != employee.company:
        frappe.throw("حساب الخزينة غير صالح للدفع")
    if account.account_currency != company.default_currency:
        frappe.throw("عملة الخزينة مختلفة عن عملة الشركة؛ يلزم ضبط سعر التحويل")
    refuse_overdraft(treasury, amount)

    expense_type = data.get("expenseType")
    # The two sites have different names for the same existing vehicle category.
    if expense_type == "أخرى - مصروف سيارة" and not frappe.db.exists("Expense Claim Type", expense_type):
        expense_type = "أخري - مصروفات سيارة"
    if not frappe.db.exists("Expense Claim Type", expense_type):
        frappe.throw("نوع المصروف غير موجود على هذا الموقع")

    # Every document and its ledger entries commit together at the HTTP boundary.
    stage = "إنشاء المصروف"
    try:
        claim = frappe.get_doc({
            "doctype": "Expense Claim", "employee": employee.name,
            "company": company.name, "currency": company.default_currency,
            "exchange_rate": 1, "posting_date": expense_date,
            "approval_status": "Approved", "is_paid": 0,
            "payable_account": company.default_payable_account,
            "cost_center": company.cost_center, "mode_of_payment": treasury.mode_of_payment,
            "المندوب": sales_person,
            "custom_mobile_request_id": key, "custom_mobile_request_hash": digest,
            "remark": str(data.get("note") or "")[:2000],
            "expenses": [{"expense_type": expense_type, "amount": amount,
                          "sanctioned_amount": amount, "expense_date": expense_date,
                          "cost_center": company.cost_center}],
        })
        # Unique request field serializes concurrent retries at insert time.
        from red_app.field_operations import set_expense_approver
        set_expense_approver(claim)
        claim.insert(ignore_permissions=True)
        if data.get("licensePlate"):
            stage = "اعتماد سجل السيارة"
            frappe.db.sql("select name from `tabVehicle` where name=%s for update", (data["licensePlate"],))
            vehicle = frappe.get_doc("Vehicle", data["licensePlate"])
            vehicle.check_permission("read")
            if vehicle.employee != employee.name and not roles.intersection({"System Manager", "WF - General Manager"}):
                frappe.throw("السيارة غير مخصصة للموظف الحالي", frappe.PermissionError)
            odometer = flt(data.get("odometer"))
            if not math.isfinite(odometer) or odometer < flt(vehicle.last_odometer):
                frappe.throw("قراءة العداد أقل من آخر قراءة مسجلة")
            log = frappe.get_doc({
                "doctype": "Vehicle Log", "employee": employee.name,
                "license_plate": vehicle.name, "date": expense_date,
                "odometer": odometer, "last_odometer": vehicle.last_odometer,
            })
            if data.get("type") == "Fuel":
                quantity = flt(data.get("fuelQty"))
                if not math.isfinite(quantity) or quantity <= 0:
                    frappe.throw("أدخل كمية وقود صحيحة")
                log.fuel_qty = quantity
                log.price = amount / quantity
            else:
                details = data.get("serviceDetail") or []
                if len(details) != 1:
                    frappe.throw("حدد بند صيانة السيارة")
                log.append("service_detail", {"service_item": details[0].get("service_item"),
                    "type": "Service", "frequency": "Mileage", "expense_amount": amount})
            log.flags.ignore_permissions = True
            log.insert()
            log.submit()
            claim.vehicle_log = log.name
            claim.save(ignore_permissions=True)
        stage = "اعتماد المصروف"
        claim.flags.ignore_permissions = True
        claim.submit()
        stage = "إنشاء واعتماد سند الدفع"
        from hrms.overrides.employee_payment_entry import get_payment_entry_for_employee
        payment = get_payment_entry_for_employee("Expense Claim", claim.name, bank_account=treasury.account)
        payment.mode_of_payment = treasury.mode_of_payment
        payment.posting_date = expense_date
        payment.reference_no = claim.name
        payment.reference_date = expense_date
        if payment.meta.has_field("المندوب"):
            payment.set("المندوب", sales_person)
        payment.flags.ignore_permissions = True
        payment.insert()
        payment.submit()
        return _confirmed_result(claim.name)
    except frappe.DuplicateEntryError:
        # The first request may have committed while this one waited for its key.
        frappe.throw("الطلب قيد التنفيذ أو تم تسجيله؛ أعد المحاولة بنفس الطلب للتحقق")
    except (frappe.ValidationError, frappe.PermissionError) as exc:
        frappe.throw(f"{stage}: {exc}", type(exc))


def refuse_overdraft(treasury, amount):
    """An expense takes no more than the treasury holds. The app looks for «الرصيد لا يسمح» in the message.

    The rows are locked until the expense is committed, so two sent together cannot both spend the same money.
    """
    held = flt(frappe.db.sql("""select sum(debit - credit) from `tabGL Entry`
        where account=%s and is_cancelled=0 and posting_date<=%s for update""", (treasury.account, getdate()))[0][0], 2)
    if flt(amount, 2) > held:
        frappe.throw(f"عفوًا، الرصيد لا يسمح. رصيد الخزنة «{treasury.treasury_name or treasury.name}» "
                     f"{held:,.2f}، والمبلغ المطلوب {flt(amount, 2):,.2f}")


def _confirmed_result(name):
    claim = frappe.get_doc("Expense Claim", name)
    payments = frappe.db.sql("""select p.name from `tabPayment Entry` p
        join `tabPayment Entry Reference` r on r.parent=p.name
        where r.reference_doctype='Expense Claim' and r.reference_name=%s
        and p.docstatus=1""", (name,), as_dict=True)
    if claim.docstatus != 1 or claim.is_paid or len(payments) != 1:
        frappe.throw("المصروف ليس له سند دفع معتمد واحد؛ يلزم مراجعة الإدارة قبل إعادة الدفع")
    return {"expense_claim": name, "payment_entry": payments[0].name,
            "vehicle_log": claim.vehicle_log, "status": "paid"}


def install():
    """Explicit deployment migration; does not change existing paid claims."""
    from frappe.custom.doctype.custom_field.custom_field import create_custom_fields
    # Before the first tab they would get a "Details" tab of their own.
    out_of_sight = {"hidden": 1, "print_hide": 1, "insert_after": "status"}
    create_custom_fields({"Expense Claim": [
        {"fieldname": "custom_mobile_request_id", "label": "Mobile Request ID",
         "fieldtype": "Data", "unique": 1, "read_only": 1, "no_copy": 1,
         **out_of_sight},
        {"fieldname": "custom_mobile_request_hash", "label": "Mobile Request Hash",
         "fieldtype": "Data", "read_only": 1, "no_copy": 1,
         **out_of_sight},
    ]})
