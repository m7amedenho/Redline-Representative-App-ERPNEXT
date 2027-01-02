"""Read-only view of the treasuries held by the signed-in manager's own reps.

The team always comes from mobile_team.team_scope, never from the client. No
Treasury permission is granted: these treasuries stay out of the manager's own
list and pickers, so money can not be recorded into a rep's treasury by mistake.
"""
from datetime import date

import frappe
from frappe.utils import cint, flt

from red_app.field_operations import add_balances, ledger_order
from red_app.document_path import picture
from red_app.mobile_team import team_scope


def assign(reps, treasuries, employees, users, me):
    """{sales person: [treasury]} for treasuries linked to a rep by employee or user."""
    result = {}
    for rep in reps:
        if rep["custom_user"] == me:
            continue
        result[rep["name"]] = [
            t for t in treasuries
            if (rep["employee"] and rep["employee"] in employees.get(t["name"], ()))
            or (rep["custom_user"] and rep["custom_user"] in users.get(t["name"], ()))
        ]
    return result


def _links(child, field, names):
    result = {}
    if names:
        for row in frappe.get_all(child, filters={"parenttype": "Treasury", "parent": ["in", names]},
                                  fields=["parent", field], limit_page_length=0):
            result.setdefault(row.parent, set()).add(row[field])
    return result


def _team():
    company, reps = team_scope()
    rows = frappe.get_all("Treasury", filters={"is_group": 0, "is_active": 1, "company": company,
                                               "account": ["is", "set"]},
                          fields=["name", "treasury_name", "currency", "account"],
                          order_by="lft", limit_page_length=0)
    names = [r.name for r in rows]
    return company, reps, assign(reps, rows, _links("Treasury Employee", "employee", names),
                                 _links("Treasury Allowed User", "user", names), frappe.session.user)


@frappe.whitelist()
def treasuries():
    company, reps, owned = _team()
    accounts = {t.account for rows in owned.values() for t in rows}
    balances = {}
    if accounts:
        balances = dict(frappe.db.sql("""select account,
                sum(debit_in_account_currency - credit_in_account_currency)
            from `tabGL Entry` where company=%(company)s and is_cancelled=0
            and account in %(accounts)s group by account""",
            {"company": company, "accounts": tuple(accounts)}))
    return [{"sales_person": rep.name, "label": rep.sales_person_name or rep.name,
             "picture": picture(rep.custom_user) if rep.custom_user else None,
             "treasuries": [{"name": t.name, "label": t.treasury_name or t.name, "account": t.account,
                             "currency": t.currency, "balance": flt(balances.get(t.account), 2)}
                            for t in owned[rep.name]]}
            for rep in reps if rep.name in owned]


@frappe.whitelist()
def ledger(start, end, account, offset=0, newest_first=0):
    """Same answer as field_operations.ledger, for a treasury of the team."""
    start, end = date.fromisoformat(start), date.fromisoformat(end)
    if start > end or cint(offset) < 0:
        frappe.throw("الفترة غير صحيحة")
    company, _, owned = _team()
    if not isinstance(account, str) or account not in {t.account for rows in owned.values() for t in rows}:
        frappe.throw("الخزنة خارج نطاق فريقك", frappe.PermissionError)
    scope = {"company": company, "account": account, "is_cancelled": 0}
    period = dict(scope, posting_date=["between", [start, end]])

    def totals(filters):
        row = frappe.get_all("GL Entry", filters=filters,
                             fields=[{"SUM": "debit", "as": "dr"}, {"SUM": "credit", "as": "cr"}])[0]
        return flt(row.dr), flt(row.cr)

    before_dr, before_cr = totals(dict(scope, posting_date=["<", start]))
    dr, cr = totals(period)
    opening = before_dr - before_cr
    rows = frappe.get_all("GL Entry", filters=period,
                          fields=["name", "posting_date", "voucher_type", "voucher_no", "against",
                                  "debit", "credit", "remarks"],
                          order_by=ledger_order(newest_first),
                          limit_start=cint(offset), limit_page_length=51)
    if cint(newest_first):
        skipped = frappe.get_all("GL Entry", filters=period, fields=["debit", "credit"],
                                 order_by=ledger_order(1), limit_page_length=cint(offset)) if cint(offset) else []
        add_balances(rows, opening + dr - cr, skipped)
    return dict(company=company, opening=opening, debit=dr, credit=cr, closing=opening + dr - cr,
                rows=rows[:50], more=len(rows) > 50)
