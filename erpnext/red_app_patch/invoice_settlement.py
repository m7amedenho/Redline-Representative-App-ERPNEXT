"""The rep makes the invoice, then collects its money, and only then is the invoice approved. ERPNext settles no draft, so
the receipt waits on the account of the customer: when the invoice is approved it is paid from there, instead of standing
as unpaid beside the money that paid it.

The rep may choose the waiting invoice, and the money is kept for it. Otherwise it takes what is left of the receipts made
after it. About money that was there before, the rep was asked while making it; a receipt marked as an advance is left
alone."""

import frappe
from frappe.utils import cint, flt

from red_app.auto_settle import ADVANCE

# On the receipt. A plain name: a link would keep the draft from being deleted, and the invoice from being cancelled.
FOR = "custom_for_invoice"
REFUSED = ("مرفوض", "Rejected")


@frappe.whitelist()
def waiting(customer):
    """The invoices of a customer not approved yet, with what is still to be collected for each."""
    from red_app.field_operations import _check_customer, _company

    _check_customer(customer)
    rows = frappe.get_list("Sales Invoice", filters={
        "customer": customer, "company": _company(), "docstatus": 0, "is_return": 0, "is_pos": 0,
        "workflow_state": ["not in", REFUSED]}, fields=["name", "posting_date", "grand_total", "rounded_total", "total_advance", "workflow_state"],
        order_by="creation desc", limit_page_length=50)
    kept = dict(frappe.db.sql(f"""select {FOR}, sum(unallocated_amount) from `tabPayment Entry` where docstatus=1
        and {FOR} in %s group by {FOR}""", ([r.name for r in rows] or [""],)))
    for row in rows:
        total = flt(row.pop("rounded_total") or row.grand_total, 2)
        row.grand_total = total
        row.left = max(flt(total - flt(row.pop("total_advance")) - flt(kept.get(row.name)), 2), 0)
    return rows


def keep_for(receipt, name, due):
    """Money for one invoice alone. [due]: what the customer owes, as the app gets it. Returns what is paid at once, when
    it was approved before the receipt arrived. The money is in the hands of the rep: no answer here turns it away."""
    invoice = frappe.db.get_value("Sales Invoice", name, ["customer", "company"], as_dict=True) if isinstance(name, str) else None
    if invoice and (invoice.customer, invoice.company) != (receipt.party, receipt.company):
        frappe.throw("الفاتورة ليست لهذا العميل")
    receipt.set(ADVANCE, 1)
    receipt.set(FOR, name if invoice else None)
    left, rows = flt(receipt.paid_amount, 2), []
    for debt in due:
        part = min(left, flt(debt["outstanding_amount"], 2))
        if (debt["voucher_type"], debt["voucher_no"]) == ("Sales Invoice", name) and part > 0:
            rows.append({"reference_doctype": "Sales Invoice", "reference_name": name, "allocated_amount": part,
                         "payment_term": debt.get("payment_term")})
            left = flt(left - part, 2)
    return rows


def take_receipts(doc, method=None):
    """Before the invoice is validated, so that ERPNext checks the rows and the totals as it does its own."""
    if (doc.get("_action") != "submit" or not doc.get("custom_field_request_key") or cint(doc.is_return) or cint(doc.is_pos)
            or cint(doc.allocate_advances_automatically)):
        return
    receipts = frappe.get_all("Payment Entry", filters={
        "docstatus": 1, "payment_type": "Receive", "party_type": "Customer", "party": doc.customer, "company": doc.company,
        "unallocated_amount": [">", 0]}, fields=["name", "creation", ADVANCE, FOR], order_by="creation")
    own = [r.name for r in receipts if r[FOR] == doc.name]
    later = [r.name for r in receipts if not r[FOR] and not r[ADVANCE] and r.creation >= frappe.utils.get_datetime(doc.creation)]
    if not own and not later:
        return
    order = {name: i for i, name in enumerate([*own, *later])}
    taken = {row.reference_name for row in doc.advances}
    left = flt(doc.get_amount_to_allocate() - sum(flt(row.allocated_amount) for row in doc.advances), 2)
    entries = [e for e in doc.get_advance_entries() if e.reference_type == "Payment Entry" and e.reference_name in order
               and e.reference_name not in taken and not e.get("against_order")]
    for entry in sorted(entries, key=lambda e: order[e.reference_name]):
        if left <= 0:
            break
        part = min(left, flt(entry.amount))
        doc.append("advances", {
            "reference_type": entry.reference_type, "reference_name": entry.reference_name, "reference_row": entry.reference_row,
            "remarks": entry.remarks, "advance_amount": flt(entry.amount), "allocated_amount": part,
            "ref_exchange_rate": flt(entry.exchange_rate), "difference_posting_date": doc.posting_date,
            "account": entry.get("paid_from")})
        left = flt(left - part, 2)


def install():
    """bench --site <site> execute red_app.invoice_settlement.install"""
    from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

    create_custom_fields({"Payment Entry": [{
        "fieldname": FOR, "label": "محصّل عن فاتورة", "fieldtype": "Data", "insert_after": ADVANCE, "read_only": 1,
        "no_copy": 1, "depends_on": f"eval:doc.{FOR}", "module": "Red App",
        "description": "يُخصم المبلغ من هذه الفاتورة عند اعتمادها"}]})
