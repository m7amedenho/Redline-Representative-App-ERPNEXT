"""Everything about one customer visit, for the page a visit notice opens in the app. Read-only.

Whose visits a user may open is decided by mobile_activity: a rep's own, a region manager's team,
everybody's for a general manager.
"""
import frappe
from frappe.utils import flt, getdate

from red_app.mobile_activity import _scope

RECEIPT = "custom_رقم_الإيصال_الورقي"
STATES = {0: "مسودة", 1: "معتمد", 2: "ملغي"}


def split_receipts(rows, times):
    """(the visit's own receipts, the customer's other receipts of that day)

    times: (the receipt linked, the paper number) of each time the customer was visited that day.

    A receipt belongs to the visit when the visit points to it, or when both carry the same paper
    number. Anything else of that day is shown apart, never as if it were the visit's.
    """
    names = set()
    for linked, paper in times:
        own = {r["name"] for r in rows if r["name"] == linked}
        if not own and paper:
            own = {r["name"] for r in rows if (r["paper"] or "").strip() == paper}
        names |= own
    return [r for r in rows if r["name"] in names], [r for r in rows if r["name"] not in names]


@frappe.whitelist()
def details(name):
    allowed, _ = _scope()
    fields = ["name", "customer", "customer_name", "owner", "sales_person", "visit_datetime", "receipt_number", "reference_doctype", "reference_name"]
    visit = frappe.db.get_value("Customer Visit", name, fields, as_dict=True) if isinstance(name, str) else None
    # The same answer for a missing visit and someone else's, so names cannot be probed.
    owners = {p.custom_user for p in allowed if p.custom_user}
    if not visit or (visit.sales_person not in {p.name for p in allowed} if visit.sales_person else visit.owner not in owners):
        frappe.throw("الزيارة خارج نطاقك", frappe.PermissionError)

    from red_app.visit_day import stops_of

    times = stops_of([visit.name]).get(visit.name) or [visit]
    linked = [t.reference_name for t in times if t.reference_doctype == "Payment Entry" and t.reference_name]
    rows = frappe.db.sql(f"""select name, posting_date date, base_paid_amount amount, mode_of_payment mode, `{RECEIPT}` paper,
            remarks, docstatus from `tabPayment Entry`
        where payment_type='Receive' and party_type='Customer' and party=%(customer)s
        and (name in %(linked)s or (docstatus=1 and posting_date=%(day)s
            and (`المندوب`=%(rep)s or coalesce(`المندوب`,'')=''))) order by creation""",
        {"customer": visit.customer, "linked": linked or [""], "day": getdate(visit.visit_datetime), "rep": visit.sales_person}, as_dict=True)
    own, others = split_receipts(rows, [(t.reference_name if t.reference_doctype == "Payment Entry" else None, (t.receipt_number or "").strip()) for t in times])

    sales = []
    for doctype, document in dict.fromkeys((t.reference_doctype, t.reference_name) for t in times):
        if doctype not in ("Sales Order", "Sales Invoice") or not document:
            continue
        date = "transaction_date" if doctype == "Sales Order" else "posting_date"
        sale = frappe.db.get_value(doctype, document, ["name", f"{date} as date", "base_grand_total as amount", "docstatus"], as_dict=True)
        if sale:
            sales.append(sale)
            sale.doctype = doctype
    for row in [*rows, *sales]:
        row.doctype = row.doctype or "Payment Entry"
        row.amount = flt(row.amount, 2)
        row.state = STATES[row.pop("docstatus")]
        row.can_open = bool(frappe.has_permission(row.doctype, "read", doc=row.name))
        # ERPNext writes this text itself when the rep leaves the field empty.
        if (row.get("remarks") or "").startswith(("Amount ", "المبلغ ")):
            row.remarks = None

    customer = visit.customer and frappe.db.get_value("Customer", visit.customer, ["customer_name", "mobile_no", "custom_رقم_الهاتف as phone",
        "custom_رقم_الهاتف_اخر as other_phone", "custom_العنوان as address"], as_dict=True) or frappe._dict()
    before = frappe.db.sql("""select v.customer, coalesce(c.customer_name, v.customer_name, v.customer) label, v.visit_datetime
        from `tabCustomer Visit` v left join tabCustomer c on c.name=v.customer
        where (v.sales_person=%s or (coalesce(v.sales_person,'')='' and %s='' and v.owner=%s))
        and v.docstatus<2 and v.name!=%s and v.visit_datetime>=%s and v.visit_datetime<%s
        order by v.visit_datetime""", (visit.sales_person or None, visit.sales_person or "", visit.owner, visit.name, getdate(visit.visit_datetime), visit.visit_datetime), as_dict=True)
    return {
        "customer_name": customer.customer_name or visit.customer_name or visit.customer,
        "phones": [p for p in dict.fromkeys((customer.phone, customer.other_phone, customer.mobile_no)) if p],
        "address": customer.address,
        "currency": frappe.db.get_default("currency") or "",
        "number": len(before) + 1,
        "came_from": before[-1].label if before else None,
        "receipts": own, "other_receipts": others, "sales": sales,
        "sale": sales[0] if sales else None,  # the app before 2.4.0
    }
