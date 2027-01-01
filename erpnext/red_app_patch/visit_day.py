"""One visit for a customer in a day, however many times the rep went back.

Every time keeps its own hour, type, notes, paper receipt, place and document as a row of the visit. The visit itself
says them together: it is dated at the first one, its type names all of them, and its notes are a line for each with
the hour it was written at. Only what the app sends is joined; what the office writes in ERPNext stays as it is.
"""
import frappe
from frappe.utils import get_datetime, getdate, now_datetime

VISIT, STOP = "Customer Visit", "Customer Visit Stop"
KEY = "custom_field_request_key"
DETAILS = ("visit_type", "notes", "receipt_number", "location", "reference_doctype", "reference_name")


def hour(at):
    at = get_datetime(at)
    return f"{at.hour % 12 or 12}:{at.minute:02d} {'ص' if at.hour < 12 else 'م'}"


def line(stop):
    """10:15 ص | تجارب: what was written then"""
    notes = (stop.get("notes") or "").strip()
    return f"{hour(stop.get('visit_datetime'))} | {stop.get('visit_type')}" + (f": {notes}" if notes else "")


def written(stops):
    return "\n".join(line(stop) for stop in stops)


def with_key(key):
    """The visit that already holds this request: the phone asks again when the answer was lost on the way."""
    name = frappe.db.get_value(STOP, {"request_key": key, "parenttype": VISIT}, "parent")
    return frappe.db.get_value(VISIT, name, ["name", "owner", "docstatus"], as_dict=True) if name else None


def _earlier(doc, at):
    """The visit this user already recorded that day for the same customer, or for the same name not yet a customer."""
    filters = {"owner": frappe.session.user, "docstatus": 0,
               "visit_datetime": ["between", [getdate(at), getdate(at)]]}
    if doc.customer:
        filters["customer"] = doc.customer
    else:
        filters.update(customer=["is", "not set"], customer_name=(doc.customer_name or "").strip())
    names = frappe.get_all(VISIT, filters=filters, pluck="name", order_by="visit_datetime, creation", limit_page_length=1)
    return names[0] if names else None


def _row(doc):
    return {"visit_datetime": get_datetime(doc.visit_datetime), "request_key": doc.get(KEY), **{f: doc.get(f) for f in DETAILS}}


def add(visit, stop):
    """Put one more time in the visit. Notes the office changed meanwhile stay, with the new line under them."""
    from red_app.field_operations import AND, split_visit_types, visit_type_options

    first = not visit.get("stops")
    if first:
        visit.append("stops", _row(visit))
    ours = first or (visit.notes or "").strip() == written(visit.stops)
    visit.append("stops", stop)
    visit.stops.sort(key=lambda row: get_datetime(row.visit_datetime))
    for idx, row in enumerate(visit.stops, 1):
        row.idx = idx
    visit.notes = written(visit.stops) if ours else f"{(visit.notes or '').strip()}\n{line(stop)}".strip()
    visit.visit_datetime = visit.stops[0].visit_datetime
    chosen = {kind for row in visit.stops for kind in split_visit_types(row.visit_type)}
    visit.visit_type = AND.join(kind for kind in visit_type_options() if kind in chosen) or visit.visit_type
    papers = list(dict.fromkeys(p for p in ((row.receipt_number or "").strip() for row in visit.stops) if p))
    while len(AND.join(papers)) > 140:  # each one is in its own row
        papers.pop()
    visit.receipt_number = AND.join(papers) or None
    visit.location = visit.location or stop["location"]
    if not visit.reference_name and stop["reference_name"]:
        visit.reference_doctype, visit.reference_name = stop["reference_doctype"], stop["reference_name"]


def join(doc):
    """Add a visit the app sent, not saved yet, to the one of its day. None when it is the first."""
    from red_app.field_operations import NEW_CUSTOMER_VISIT, before_visit, field_user

    doc.visit_datetime = get_datetime(doc.visit_datetime or now_datetime())
    name = _earlier(doc, doc.visit_datetime)
    if not name:
        return None
    visit = frappe.get_doc(VISIT, name, for_update=True)
    if (visit.visit_type == NEW_CUSTOMER_VISIT) != (doc.visit_type == NEW_CUSTOMER_VISIT):
        return None
    # All that a visit of its own would have been asked for.
    before_visit(doc)
    doc.validate()
    if field_user(frappe.session.user) and '"Point"' not in (doc.location or "").replace(" ", ""):
        frappe.throw("لا يمكن تسجيل زيارة بدون الموقع. شغّل GPS وحاول مرة أخرى.")
    add(visit, _row(doc))
    visit.save(ignore_permissions=True)  # their own visit, and the customer was checked
    return visit


def stops_of(names):
    """{visit: its rows in order}, for the visits that have more than one time."""
    rows = frappe.get_all(STOP, filters={"parenttype": VISIT, "parent": ["in", names]}, order_by="parent, idx",
                          fields=["parent", "visit_datetime", "visit_type", "notes", "receipt_number", "reference_doctype",
                                  "reference_name"], limit_page_length=0) if names else []
    found = {}
    for row in rows:
        found.setdefault(row.pop("parent"), []).append(row)
    return found
