"""The company the mobile app works in.

An employee works in the company of their own record, as before. A manager with several companies picks one in the
app, which names it in a request header; with nothing picked it is the user's default company. The phone may only
choose among the companies ERPNext lets this user read.
"""
from urllib.parse import unquote

import frappe

HEADER = "X-Red-Company"


def choose(names, asked, default):
    """The company to work in, or None when it can not be known. Asking for one outside `names` is refused."""
    if asked:
        if asked not in names:
            raise ValueError(asked)
        return asked
    if len(names) == 1:
        return names[0]
    return default if default in names else None


def available():
    user = frappe.session.user
    own = frappe.get_all("Employee", filters={"status": "Active", "user_id": user}, pluck="company", limit_page_length=2)
    if len(own) == 1:
        return own
    return frappe.get_list("Company", pluck="name", order_by="creation", limit_page_length=0)


def asked():
    """Named by the document being saved, else by the request."""
    if frappe.flags.red_company:
        return frappe.flags.red_company
    request = getattr(frappe.local, "request", None)
    return unquote(request.headers.get(HEADER) or "") if request else ""


def current():
    names = available()
    try:
        return choose(names, asked(), frappe.defaults.get_user_default("Company"))
    except ValueError:
        frappe.throw("الشركة المختارة غير متاحة لحسابك. اختر شركة أخرى.", frappe.PermissionError)


def picked():
    """The company named by the app, checked, or None when it named none."""
    return current() if asked() else None


@frappe.whitelist()
def my_companies():
    names = available()
    return {"companies": names, "default": choose(names, "", frappe.defaults.get_user_default("Company"))}
