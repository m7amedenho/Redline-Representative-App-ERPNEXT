"""What a manager wants to know about the team, and about each rep in it. Read-only.

Who is in the team always comes from mobile_team.team_scope; a rep named by the phone may only be
one of them. The totals are those of mobile_team.dashboard, so no two screens disagree.
"""
from datetime import timedelta

import frappe
from frappe.utils import add_months, flt, get_datetime, getdate, now_datetime

from red_app.document_path import picture
from red_app.mobile_team import dashboard, team_scope

TOP = 10


def period(month=None, today=None):
    """(first day, day after the last, the same stretch of the month before).

    A month still going on is compared with the same number of days, not with a whole month."""
    today = getdate(today)
    day = getdate(month) if month else today
    start = day.replace(day=1)
    end = getdate(add_months(start, 1))
    before = getdate(add_months(start, -1))
    until = min(end, today + timedelta(days=1)) if start <= today else end
    before_until = min(before + (until - start), start) if until < end else start
    return start, end, before, before_until


def by(rows, key="rep"):
    return {row[key]: row for row in rows}


def days_of(start, end, today, *series):
    """One row for each day up to today, with a number from each of the {day: amount}."""
    last = min(end - timedelta(days=1), today)
    rows, day = [], start
    while day <= last:
        rows.append({"date": str(day), **{name: flt(values.get(day), 2) for name, values in series}})
        day += timedelta(days=1)
    return rows


def _customers(reps):
    """{customer: rep}, once each: the rep of the line, else the only one in the customer's own team.
    The same rule as mobile_team.dashboard."""
    return dict(frappe.db.sql("""select * from (select c.name, coalesce(nullif(t.custom_sales_person,''),
            (select case when count(*)=1 then max(s.sales_person) end from `tabSales Team` s
             where s.parent=c.name and s.parenttype='Customer')) rep
        from tabCustomer c join tabTerritory t on t.name=c.territory) x where x.rep in %(reps)s""",
        {"reps": reps}))


def _args(reps, month):
    start, end, before, until = period(month)
    company, _ = team_scope()
    customers = _customers(tuple(r["name"] for r in reps) or ("",))
    return customers, {"company": company, "start": start, "end": end, "before": before, "until": until,
                       "reps": tuple(r["name"] for r in reps) or ("",), "today": getdate(),
                       "customers": tuple(customers) or ("",)}


SALES = """from `tabSales Invoice` i join `tabSales Team` s on s.parent=i.name and s.parenttype='Sales Invoice'
    where s.sales_person in %(reps)s and i.company=%(company)s and i.docstatus=1"""
SHARE = "i.base_grand_total*s.allocated_percentage/100"
MONEY = """from `tabPayment Entry` p where p.company=%(company)s and p.docstatus=1 and p.party_type='Customer'
    and p.party in %(customers)s and p.payment_type in ('Receive','Pay')"""
PAID = "case when p.payment_type='Receive' then p.base_paid_amount else -p.base_paid_amount end"
IN_MONTH = "{0} >= %(start)s and {0} < %(end)s"


def _sql(query, args):
    return frappe.db.sql(query, args, as_dict=True)


def _extras(reps, customers, args):
    """{rep: what the dashboard does not say}."""
    sales = by(_sql(f"""select s.sales_person rep,
            sum(case when {IN_MONTH.format('i.posting_date')} and i.is_return=0 then 1 else 0 end) invoices,
            sum(case when {IN_MONTH.format('i.posting_date')} and i.is_return=1 then -{SHARE} else 0 end) returned,
            sum(case when i.posting_date >= %(before)s and i.posting_date < %(until)s then {SHARE} else 0 end) last_sales
        {SALES} and i.posting_date >= %(before)s and i.posting_date < %(end)s group by s.sales_person""", args))
    money, overdue = {}, {}
    for row in _sql(f"""select p.party, sum({PAID}) amount {MONEY}
            and p.posting_date >= %(before)s and p.posting_date < %(until)s group by p.party""", args):
        rep = customers[row.party]
        money[rep] = money.get(rep, 0) + flt(row.amount)
    for row in _sql("""select i.customer, sum(i.outstanding_amount) amount from `tabSales Invoice` i
            where i.company=%(company)s and i.docstatus=1 and i.customer in %(customers)s
            and i.outstanding_amount>0 and i.due_date < %(today)s group by i.customer""", args):
        rep = customers[row.customer]
        old = overdue.setdefault(rep, {"amount": 0, "customers": 0})
        old["amount"] += flt(row.amount)
        old["customers"] += 1
    visits = by(_sql("""select v.sales_person rep, count(*) today, min(v.visit_datetime) first,
            max(v.visit_datetime) last from `tabCustomer Visit` v
        where v.sales_person in %(reps)s and v.docstatus<2 and v.visit_datetime >= %(today)s
        group by v.sales_person""", args))
    last = by(_sql("""select v.sales_person rep, v.visit_datetime at, v.territory,
            coalesce(c.customer_name, v.customer_name) customer
        from `tabCustomer Visit` v left join tabCustomer c on c.name=v.customer
        join (select sales_person, max(visit_datetime) at from `tabCustomer Visit`
              where sales_person in %(reps)s and docstatus<2 group by sales_person) m
        on m.sales_person=v.sales_person and m.at=v.visit_datetime
        where v.docstatus<2""", args))
    new = {}
    for row in frappe.get_all("Customer", filters={"name": ["in", args["customers"]],
                              "creation": ["between", [args["start"], args["end"] - timedelta(days=1)]]},
                              pluck="name", limit_page_length=0):
        new[customers[row]] = new.get(customers[row], 0) + 1
    count = {}
    for rep in customers.values():
        count[rep] = count.get(rep, 0) + 1
    people = {p.name: p for p in frappe.get_all("Employee", filters={"name": ["in", [r["employee"] for r in reps]]},
              fields=["name", "cell_number", "designation"], limit_page_length=0)}
    cash = _cash(args["company"])
    result = {}
    for rep in reps:
        name = rep["name"]
        mine, seen, at = sales.get(name) or {}, visits.get(name) or {}, last.get(name) or {}
        person = people.get(rep["employee"]) or {}
        result[name] = {
            "invoices": int(mine.get("invoices") or 0), "returned": flt(mine.get("returned"), 2),
            "last_sales": flt(mine.get("last_sales"), 2), "last_collections": flt(money.get(name), 2),
            "overdue": flt((overdue.get(name) or {}).get("amount"), 2),
            "overdue_customers": (overdue.get(name) or {}).get("customers", 0),
            "customers": count.get(name, 0), "new_customers": new.get(name, 0),
            "visits_today": int(seen.get("today") or 0),
            "first_today": str(seen["first"]) if seen.get("first") else None,
            "last_visit": {"at": str(at["at"]), "customer": at.get("customer"),
                           "territory": at.get("territory")} if at else None,
            "cash": cash.get(name), "phone": person.get("cell_number"), "position": person.get("designation"),
        }
    return result


def _cash(company):
    """{rep: what their treasuries hold, in the company's currency}."""
    from red_app.mobile_team_treasury import treasuries

    currency = frappe.get_cached_value("Company", company, "default_currency")
    return {row["sales_person"]: flt(sum(t["balance"] for t in row["treasuries"] if t["currency"] == currency), 2)
            for row in treasuries() if row["treasuries"]}


def _days(args):
    sales = {r.day: r.amount for r in _sql(f"""select i.posting_date day, sum({SHARE}) amount {SALES}
        and {IN_MONTH.format('i.posting_date')} group by 1""", args)}
    money = {r.day: r.amount for r in _sql(f"""select p.posting_date day, sum({PAID}) amount {MONEY}
        and {IN_MONTH.format('p.posting_date')} group by 1""", args)}
    visits = {r.day: r.amount for r in _sql(f"""select date(v.visit_datetime) day, count(*) amount
        from `tabCustomer Visit` v where v.sales_person in %(reps)s and v.docstatus<2
        and {IN_MONTH.format('v.visit_datetime')} group by 1""", args)}
    return days_of(args["start"], args["end"], args["today"],
                   ("sales", sales), ("collections", money), ("visits", visits))


def _items(args):
    return _sql(f"""select d.item_code code, max(d.item_name) label, max(d.stock_uom) uom, sum(d.stock_qty) qty,
            sum(d.base_net_amount*s.allocated_percentage/100) amount
        from `tabSales Invoice Item` d join `tabSales Invoice` i on i.name=d.parent
        join `tabSales Team` s on s.parent=i.name and s.parenttype='Sales Invoice'
        where s.sales_person in %(reps)s and i.company=%(company)s and i.docstatus=1
        and coalesce(i.is_opening,'No')!='Yes' and {IN_MONTH.format('i.posting_date')}
        group by d.item_code order by amount desc limit {TOP}""", args)


def _buyers(args):
    return _sql(f"""select i.customer name, max(i.customer_name) label, sum({SHARE}) amount, count(*) invoices
        {SALES} and {IN_MONTH.format('i.posting_date')}
        group by i.customer having amount>0 order by amount desc limit {TOP}""", args)


def _debtors(args):
    rows = _sql(f"""select g.party name, max(c.customer_name) label, sum(g.debit-g.credit) amount
        from `tabGL Entry` g join tabCustomer c on c.name=g.party
        where g.company=%(company)s and g.is_cancelled=0 and g.party_type='Customer'
        and g.party in %(customers)s and g.posting_date <= %(today)s
        group by g.party having amount>0.005 order by amount desc limit {TOP}""", args)
    late = by(_sql("""select i.customer name, sum(i.outstanding_amount) amount, min(i.due_date) since
        from `tabSales Invoice` i where i.company=%(company)s and i.docstatus=1 and i.customer in %(customers)s
        and i.outstanding_amount>0 and i.due_date < %(today)s group by i.customer""", args), "name")
    for row in rows:
        old = late.get(row.name)
        row.overdue = flt(old.amount, 2) if old else 0
        row.days = (args["today"] - getdate(old.since)).days if old else None
    return rows


@frappe.whitelist()
def overview(month=None):
    """The dashboard, and for each rep and the whole team what it does not say."""
    answer = dashboard(month)
    _, reps = team_scope()
    customers, args = _args(reps, month)
    extras = _extras(reps, customers, args)
    pictures = {rep["name"]: picture(rep["custom_user"]) for rep in reps if rep["custom_user"]}
    for row in answer["reps"]:
        row.update(extras.get(row["sales_person"]) or {})
        row["picture"] = pictures.get(row["sales_person"])
    return {**answer, "days": _days(args), "items": _items(args), "buyers": _buyers(args),
            "debtors": _debtors(args), "now": str(now_datetime())}


@frappe.whitelist()
def member(sales_person, month=None):
    """Everything about one rep of the team."""
    _, reps = team_scope()
    rep = next((r for r in reps if r["name"] == sales_person), None)
    if not rep:
        frappe.throw("هذا المندوب خارج نطاق فريقك", frappe.PermissionError)
    customers, args = _args([rep], month)
    args["user"] = rep["custom_user"] or ""
    args["employee"] = rep["employee"] or ""
    person = frappe.db.get_value("Sales Person", rep["name"],
                                 ["custom_car_warehouse", "custom_transit_warehouse"], as_dict=True)
    stock = _sql("""select b.item_code code, t.item_name label, t.stock_uom uom, b.actual_qty qty
        from tabBin b join tabItem t on t.name=b.item_code
        where b.warehouse=%(car)s and b.actual_qty>0 order by b.actual_qty desc limit 300""",
        {"car": person.custom_car_warehouse}) if person.custom_car_warehouse else []
    expenses = _sql(f"""select d.expense_type label, sum(d.base_sanctioned_amount) amount
        from `tabExpense Claim Detail` d join `tabExpense Claim` e on e.name=d.parent
        where e.company=%(company)s and e.docstatus=1 and {IN_MONTH.format('e.posting_date')}
        and (e.`المندوب` in %(reps)s or (coalesce(e.`المندوب`,'')='' and e.employee=%(employee)s))
        group by 1 order by amount desc""", args)
    from red_app.field_operations import split_visit_types

    kinds = {}
    for row in _sql(f"""select v.visit_type, count(*) n from `tabCustomer Visit` v
            where v.sales_person in %(reps)s and v.docstatus<2 and {IN_MONTH.format('v.visit_datetime')}
            group by 1""", args):
        for kind in split_visit_types(row.visit_type):
            kinds[kind] = kinds.get(kind, 0) + row.n
    pending = []
    if args["user"]:
        for doctype, party, amount in (("Sales Invoice", "customer_name", "base_grand_total"),
                                       ("Sales Order", "customer_name", "base_grand_total"),
                                       ("Material Request", "''", "null")):
            pending += _sql(f"""select '{doctype}' doctype, name, {party} label, {amount} amount, creation at,
                workflow_state state from `tab{doctype}`
                where owner=%(user)s and company=%(company)s and docstatus=0
                order by creation desc limit 20""", args)
    return {
        "sales_person": rep["name"], "label": rep["sales_person_name"] or rep["name"],
        "email": frappe.db.get_value("User", rep["custom_user"], "email") if rep["custom_user"] else None,
        "lines": frappe.get_all("Territory", filters={"custom_sales_person": rep["name"]}, pluck="name",
                                order_by="name", limit_page_length=0),
        "car": person.custom_car_warehouse,
        "days": _days(args), "items": _items(args), "buyers": _buyers(args), "debtors": _debtors(args),
        "stock": stock, "expense_types": expenses,
        "visit_types": [{"label": k, "count": n} for k, n in sorted(kinds.items(), key=lambda x: -x[1])],
        "pending": sorted(pending, key=lambda r: get_datetime(r.at), reverse=True)[:30],
        "currency": frappe.get_cached_value("Company", args["company"], "default_currency"),
    }
