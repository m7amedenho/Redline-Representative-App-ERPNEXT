"""What reps did in a period: visits with their route, receipts, sales, and customers due a visit.

Read-only. A rep gets their own work and nothing else. A region manager gets their own work and
that of the reps under them in the Sales Person tree. A general manager gets everybody. The scope
is worked out here from the session; a rep named by the phone may only narrow it.
"""
import json
from datetime import timedelta

import frappe
from frappe.utils import cint, flt, getdate, now_datetime

REGION = {"WF - Region Manager", "Region Manager"}
GENERAL = {"WF - General Manager", "System Manager"}
LIMIT = 3000
FIELDS = ["name", "sales_person_name", "custom_user", "employee", "is_group", "lft", "rgt"]


def in_scope(people, user, roles, inactive=()):
    """The sales people whose work this user may see, the user first."""
    own = [p for p in people if p["custom_user"] and p["custom_user"] == user]
    if roles & GENERAL:
        others = [p for p in people if not p["is_group"] or p["custom_user"]]
    elif roles & REGION:
        others = [p for p in people if not p["is_group"]
                  and any(o["is_group"] and o["lft"] < p["lft"] and p["rgt"] < o["rgt"] for o in own)]
    else:
        others = []
    seen = {p["name"] for p in own}
    return own + [p for p in others if p["name"] not in seen and p["employee"] not in inactive]


def _office(people, user, mine):
    """People with no sales person of their own whose visits would belong to nobody: a general manager, say."""
    linked = {p.custom_user for p in people if p.custom_user}
    owners = frappe.db.sql("""select distinct owner from `tabCustomer Visit`
        where coalesce(sales_person,'')='' and docstatus<2""", pluck=True)
    users = [u for u in dict.fromkeys([*([user] if cint(mine) else []), *owners]) if u not in linked]
    names = dict(frappe.get_all("User", filters={"name": ["in", users]}, fields=["name", "full_name"], as_list=True)) if users else {}
    return [frappe._dict(name=u, sales_person_name=names.get(u), custom_user=u, employee=None, is_group=0, office=True)
            for u in users]


def point_of(location):
    """[latitude, longitude] of a Geolocation value, or None."""
    try:
        features = json.loads(location or "{}").get("features") or []
        for feature in features:
            if feature["geometry"]["type"] == "Point":
                longitude, latitude = (float(n) for n in feature["geometry"]["coordinates"][:2])
                if -90 <= latitude <= 90 and -180 <= longitude <= 180:
                    return [latitude, longitude]
    except (ValueError, TypeError, KeyError, AttributeError):
        pass
    return None


def _scope(sales_person=None, mine=False):
    user = frappe.session.user
    if user == "Guest":
        frappe.throw("سجّل الدخول أولًا", frappe.PermissionError)
    people = frappe.get_all("Sales Person", filters={"enabled": 1}, fields=FIELDS, order_by="lft", limit_page_length=0)
    left = set(frappe.get_all("Employee", filters={"status": ["!=", "Active"]}, pluck="name", limit_page_length=0))
    roles = set(frappe.get_roles(user))
    allowed = in_scope(people, user, roles, left)
    if roles & GENERAL:
        allowed += _office(people, user, mine)
    if not allowed:
        frappe.throw("حسابك غير مربوط بمندوب", frappe.PermissionError)
    chosen = [p for p in allowed if p.custom_user == user] if cint(mine) else allowed
    if sales_person:
        chosen = [p for p in chosen if p.name == sales_person]
        if not chosen:
            frappe.throw("هذا المندوب خارج نطاقك", frappe.PermissionError)
    return allowed, chosen


def _label(person):
    return person.sales_person_name or person.name


@frappe.whitelist()
def report(from_date, to_date, sales_person=None, mine=0):
    from red_app.company_choice import picked

    start, end = getdate(from_date), getdate(to_date)
    if start > end or (end - start).days > 366:
        frappe.throw("الفترة غير صحيحة")
    allowed, reps = _scope(sales_person, mine)
    names = tuple(p.name for p in reps) or ("",)
    by_owner = {p.custom_user: p.name for p in reps if p.custom_user}
    # Receipts and invoices the office writes are not somebody's field work.
    by_user = {p.custom_user: p.name for p in reps if p.custom_user and not p.office}
    args = {"start": start, "end": end, "next": end + timedelta(days=1), "reps": names,
            "users": tuple(by_user) or ("",), "owners": tuple(by_owner) or ("",),
            "limit": LIMIT + 1, "company": picked() or ""}

    visits = frappe.db.sql("""select v.name, v.sales_person, v.owner, coalesce(v.customer,'') customer,
            coalesce(c.customer_name, v.customer_name) customer_name, v.territory, v.visit_type,
            v.visit_datetime, v.notes, v.receipt_number, v.reference_doctype, v.reference_name, v.location,
            coalesce(nullif(c.`custom_رقم_الهاتف`,''), nullif(c.mobile_no,''), c.`custom_رقم_الهاتف_اخر`) phone,
            c.`custom_العنوان` address
        from `tabCustomer Visit` v left join tabCustomer c on c.name=v.customer
        where v.docstatus<2
        and (v.sales_person in %(reps)s or (coalesce(v.sales_person,'')='' and v.owner in %(owners)s))
        and v.visit_datetime>=%(start)s and v.visit_datetime<%(next)s
        order by v.visit_datetime, v.creation limit %(limit)s""", args, as_dict=True)
    collections = frappe.db.sql("""select p.name, p.`المندوب` sales_person, p.owner, p.party customer,
            p.party_name customer_name, p.posting_date, p.creation, p.base_paid_amount amount, p.mode_of_payment,
            p.`custom_رقم_الإيصال_الورقي` receipt_number
        from `tabPayment Entry` p where p.docstatus=1 and p.payment_type='Receive' and p.party_type='Customer'
        and p.posting_date between %(start)s and %(end)s
        and (%(company)s='' or p.company=%(company)s)
        and (p.`المندوب` in %(reps)s or (coalesce(p.`المندوب`,'')='' and p.owner in %(users)s))
        order by p.posting_date, p.creation limit %(limit)s""", args, as_dict=True)
    sales = frappe.db.sql("""select i.name, s.sales_person, i.owner, i.customer, i.customer_name, i.posting_date, i.creation,
            i.base_grand_total * coalesce(s.allocated_percentage, 100) / 100 amount, i.is_return, i.docstatus,
            i.workflow_state state
        from `tabSales Invoice` i
        left join `tabSales Team` s on s.parent=i.name and s.parenttype='Sales Invoice'
        where i.docstatus<2 and coalesce(i.is_opening,'No')!='Yes'
        and i.posting_date between %(start)s and %(end)s
        and (%(company)s='' or i.company=%(company)s)
        and (s.sales_person in %(reps)s or (s.sales_person is null and i.owner in %(users)s))
        and coalesce(i.workflow_state,'') not in ('مرفوض','Rejected')
        order by i.posting_date, i.creation limit %(limit)s""", args, as_dict=True)
    truncated = any(len(rows) > LIMIT for rows in (visits, collections, sales))
    visits, collections, sales = visits[:LIMIT], collections[:LIMIT], sales[:LIMIT]

    for row in visits:
        row.point = point_of(row.pop("location"))
        row.sales_person = row.sales_person or by_owner.get(row.owner, row.owner)
        row.pop("owner")
    from red_app.visit_day import stops_of

    stops = stops_of([row.name for row in visits])
    for row in visits:
        if row.name in stops:
            row.stops = stops[row.name]
    for row in [*collections, *sales]:
        row.sales_person = row.sales_person or by_user[row.pop("owner")]
        row.pop("owner", None)
        row.amount = flt(row.amount, 2)
    for row in sales:
        row.pending = row.pop("docstatus") == 0

    from red_app.field_operations import split_visit_types, visit_type_options

    types = visit_type_options()
    return {
        "from_date": str(start), "to_date": str(end),
        "currency": frappe.db.get_default("currency") or "",
        "visit_types": types + sorted({t for v in visits for t in split_visit_types(v.visit_type)} - set(types)),
        "choices": [{"name": p.name, "label": _label(p)} for p in allowed],
        "reps": [{"name": p.name, "label": _label(p),
                  **totals(p.name, visits, collections, sales)} for p in reps],
        "visits": visits, "collections": collections, "sales": sales, "truncated": truncated,
    }


def totals(rep, visits, collections, sales):
    from red_app.field_operations import split_visit_types

    mine = [v for v in visits if v["sales_person"] == rep]
    types = {}
    for visit in mine:
        for kind in split_visit_types(visit["visit_type"]):
            types[kind] = types.get(kind, 0) + 1
    return {
        "visits": len(mine), "customers": len({v["customer"] or v.get("customer_name") for v in mine}), "types": types,
        "collections": round(sum(c["amount"] for c in collections if c["sales_person"] == rep), 2),
        "sales": round(sum(s["amount"] for s in sales if s["sales_person"] == rep and not s["pending"]), 2),
    }


def _customers(reps, customer=None):
    """Active customers with the rep responsible now: their line's rep, else the customer's own sales team."""
    return frappe.db.sql(f"""select * from (select c.name, c.customer_name, c.territory, c.mobile_no,
            c.`custom_رقم_الهاتف` phone, c.`custom_رقم_الهاتف_اخر` other_phone, c.`custom_العنوان` address,
            coalesce(nullif(t.custom_sales_person,''), (select s.sales_person from `tabSales Team` s
                where s.parent=c.name and s.parenttype='Customer' order by s.idx limit 1)) sales_person,
            coalesce(nullif(t.custom_visit_frequency_days,0),30) frequency,
            (select max(v.visit_datetime) from `tabCustomer Visit` v where v.customer=c.name and v.docstatus<2) last_visit
        from tabCustomer c join tabTerritory t on t.name=c.territory
        where c.disabled=0 and c.is_frozen=0 {"and c.name=%(customer)s" if customer else ""}) x
        where x.sales_person in %(reps)s order by x.last_visit, x.customer_name""",
        {"reps": tuple(p.name for p in reps), "customer": customer}, as_dict=True)


@frappe.whitelist()
def due_visits(sales_person=None):
    """Customers never visited, or not within their line's number of days, under the rep responsible."""
    _, reps = _scope(sales_person)
    now = now_datetime()
    groups = {p.name: {"name": p.name, "label": _label(p), "customers": []} for p in reps}
    for row in _customers(reps):
        days = (now - row.last_visit).days if row.last_visit else None
        if days is None or days >= row.frequency:
            groups[row.sales_person]["customers"].append({
                "name": row.name, "label": row.customer_name or row.name, "territory": row.territory,
                "last_visit": row.last_visit, "days": days, "frequency": row.frequency})
    return [group for group in groups.values() if group["customers"]]


@frappe.whitelist()
def customer_card(customer):
    _, reps = _scope()
    rows = _customers(reps, customer) if isinstance(customer, str) else []
    if not rows:
        frappe.throw("العميل خارج نطاقك", frappe.PermissionError)
    row = rows[0]
    phones = [p for p in dict.fromkeys((row.phone, row.other_phone, row.mobile_no)) if p]
    receipt = frappe.get_all("Payment Entry", filters={"docstatus": 1, "party_type": "Customer", "party": row.name,
                             "payment_type": "Receive"}, fields=["posting_date", "base_paid_amount"],
                             order_by="posting_date desc, creation desc", limit_page_length=1)
    invoice = frappe.get_all("Sales Invoice", filters={"docstatus": 1, "customer": row.name, "is_return": 0,
                             "is_opening": "No"}, fields=["posting_date", "base_grand_total"],
                             order_by="posting_date desc, creation desc", limit_page_length=1)
    return {
        "name": row.name, "label": row.customer_name or row.name, "territory": row.territory,
        "sales_person": row.sales_person, "phones": phones, "address": row.address,
        "currency": frappe.db.get_default("currency") or "",
        "balance": flt(frappe.db.sql("""select sum(debit-credit) from `tabGL Entry`
            where is_cancelled=0 and party_type='Customer' and party=%s""", row.name)[0][0], 2),
        "last_receipt": {"date": receipt[0].posting_date, "amount": receipt[0].base_paid_amount} if receipt else None,
        "last_invoice": {"date": invoice[0].posting_date, "amount": invoice[0].base_grand_total} if invoice else None,
        "visits": frappe.get_all("Customer Visit", filters={"customer": row.name, "docstatus": ["<", 2]},
                                 fields=["visit_datetime", "visit_type", "sales_person", "notes"],
                                 order_by="visit_datetime desc", limit_page_length=5),
    }


# A visit without its place on the map is refused by the site too, not only by the app.
LOCATION_SCRIPT = "Customer Visit - Location Required"
LOCATION_CODE = '''field = frappe.get_all("Has Role", filters={"parenttype": "User", "parent": frappe.session.user,
    "role": ["in", ["WF - Sales Rep", "WF - Region Manager"]]}, limit=1)
if field and '"Point"' not in (doc.location or "").replace(" ", ""):
    frappe.throw("لا يمكن تسجيل زيارة بدون الموقع. شغّل GPS وحاول مرة أخرى.")
'''


def install():
    """bench --site <site> execute red_app.mobile_activity.install"""
    name = LOCATION_SCRIPT
    doc = frappe.get_doc("Server Script", name) if frappe.db.exists("Server Script", name) else frappe.new_doc("Server Script")
    doc.update({"name": name, "script_type": "DocType Event", "reference_doctype": "Customer Visit",
                "doctype_event": "Before Insert", "module": "Red App", "disabled": 0, "script": LOCATION_CODE})
    doc.save()
