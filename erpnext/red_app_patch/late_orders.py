"""Sales orders past their delivery date: the list of them."""
import frappe
from frappe.utils import cint, flt, getdate, today

CLOSED = ("Closed", "Completed", "Cancelled")
WAITING = "في انتظار"


def is_late(order, day):
    """Agreed or still waiting for approval, not fully delivered, and its date has passed."""
    if not order.delivery_date or getdate(order.delivery_date) >= day or cint(order.skip_delivery_note):
        return False
    if cint(order.docstatus) == 1:
        return flt(order.per_delivered) < 100 and order.status not in CLOSED
    return cint(order.docstatus) == 0 and (order.workflow_state or "").startswith(WAITING)


@frappe.whitelist(methods=["GET", "POST"])
def late():
    """Those the user may read, the longest waiting first."""
    day = getdate(today())
    orders = [o for o in frappe.get_list("Sales Order",
        filters=[["delivery_date", "<", day], ["docstatus", "<", 2], ["status", "not in", CLOSED]],
        fields=["name", "customer", "customer_name", "company", "grand_total", "delivery_date", "docstatus", "status",
                "workflow_state", "per_delivered", "skip_delivery_note", "owner", "modified"],
        order_by="delivery_date asc, creation asc", limit_page_length=0) if is_late(o, day)]
    if not orders:
        return []
    names = [o.name for o in orders]
    reps = {}
    for row in frappe.get_all("Sales Team", filters={"parenttype": "Sales Order", "parent": ["in", names]},
                              fields=["parent", "sales_person"], order_by="idx asc"):
        reps.setdefault(row.parent, row.sales_person)
    customers = {c.name: c for c in frappe.get_all("Customer", filters={"name": ["in", list({o.customer for o in orders})]},
                 fields=["name", "custom_رقم_الهاتف as phone", "custom_رقم_الهاتف_اخر as other", "mobile_no"])}
    invoices = {row.sales_order: row.parent for row in frappe.db.sql("""select distinct i.sales_order, i.parent
        from `tabSales Invoice Item` i join `tabSales Invoice` s on s.name=i.parent
        where s.docstatus=0 and coalesce(s.workflow_state,'')!='مرفوض' and i.sales_order in %s""", (names,), as_dict=True)}
    for order in orders:
        customer = customers.get(order.customer) or {}
        order.rep = reps.get(order.name) or frappe.utils.get_fullname(order.owner)
        order.phones = [p for p in dict.fromkeys(customer.get(k) for k in ("phone", "other", "mobile_no")) if p]
        # Made from it and not approved yet: a second one is not wanted.
        order.invoice = invoices.get(order.name)
        del order["owner"]
    return orders
