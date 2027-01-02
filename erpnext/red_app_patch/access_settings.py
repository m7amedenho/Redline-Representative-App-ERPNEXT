"""Who keeps which store, who sees which customers and who sees what the stock is worth.

All of it is read from the page "Redline Access Settings", so no name is written in the code.
"""
import frappe

SETTINGS = "Redline Access Settings"
COMPANY_CUSTOMERS = "عملاء الشركة"


def _read(doctype, fields):
    """The rows of one table of the page, read once for each request. Empty where the page is not installed."""
    kept = getattr(frappe.local, "redline_access", None)
    if kept is None:
        kept = frappe.local.redline_access = {}
    if doctype not in kept:
        installed = frappe.db.exists("DocType", doctype)
        kept[doctype] = frappe.get_all(doctype, filters={"parent": SETTINGS, "parenttype": SETTINGS},
                                       fields=fields, order_by="idx asc", limit_page_length=0) if installed else []
    return kept[doctype]


def forget():
    frappe.local.redline_access = None


def storekeeper(company):
    """The {user, warehouse} of a company, or None when it has no storekeeper."""
    return next((row for row in storekeepers() if row["company"] == company), None)


def storekeepers():
    return _read("Redline Storekeeper", ["company", "user", "warehouse"])


def customer_scopes():
    """{user: "company" or "reps"}; whoever is not in it keeps the normal permissions."""
    return {row["user"]: "company" if row["customers"] == COMPANY_CUSTOMERS else "reps"
            for row in _read("Redline Customer Access", ["user", "customers"])}


def sees_stock_value(user):
    return user == "Administrator" or any(row["user"] == user for row in _read("Redline Value Viewer", ["user"]))
