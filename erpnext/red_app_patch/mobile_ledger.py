"""Who and what is behind each movement of a treasury statement in the app. Read-only.

The treasury must be one the user may open: their own, or, with team, one of their reps'. Only
documents that really moved that treasury are described, whatever names the phone sends.
"""
import frappe
from frappe.utils import cint, flt

LIMIT = 1000
RECEIPT = "custom_رقم_الإيصال_الورقي"
PARTY_NAME = {"Customer": "customer_name", "Supplier": "supplier_name", "Employee": "employee_name"}
PARTY_LABEL = {"Customer": "العميل", "Supplier": "المورد", "Employee": "الموظف"}


def kind(voucher_type, payment_type, party_type, money_in):
    """What the movement is, in the words of someone holding the treasury."""
    if voucher_type == "Payment Entry":
        if payment_type == "Internal Transfer":
            return "تحويل وارد" if money_in else "تحويل صادر"
        if party_type == "Customer":
            return "تحصيل" if money_in else "رد مبلغ لعميل"
        return "قبض" if money_in else "صرف"
    return {"Journal Entry": "قيد يومية", "Expense Claim": "مصروف", "Sales Invoice": "فاتورة مبيعات",
            "Purchase Invoice": "فاتورة مشتريات"}.get(voucher_type, voucher_type)


def _check(account, team):
    if not isinstance(account, str) or frappe.session.user == "Guest":
        frappe.throw("الخزنة خارج صلاحياتك", frappe.PermissionError)
    if cint(team):
        from red_app.mobile_team_treasury import _team

        if account in {t.account for rows in _team()[2].values() for t in rows}:
            return
    else:
        own = frappe.get_list("Treasury", filters={"account": account, "is_group": 0}, pluck="name", limit_page_length=1)
        if own:
            frappe.get_doc("Treasury", own[0]).check_permission("read")
            return
    frappe.throw("الخزنة خارج صلاحياتك", frappe.PermissionError)


def _by_name(doctype, names, fields):
    if not names:
        return {}
    return {r.name: r for r in frappe.get_all(doctype, filters={"name": ["in", list(names)]},
                                              fields=["name", *fields], limit_page_length=0)}


@frappe.whitelist()
def describe(account, vouchers, team=0):
    """{voucher number: {kind, party, party_name, party_label, lines: [[label, text]]}}"""
    _check(account, team)
    vouchers = frappe.parse_json(vouchers)
    if not isinstance(vouchers, list) or len(vouchers) > LIMIT or not all(isinstance(v, str) for v in vouchers):
        frappe.throw("طلب غير صحيح")
    if not vouchers:
        return {}
    moves = frappe.db.sql("""select voucher_type, voucher_no, sum(debit-credit) amount, max(against) against
        from `tabGL Entry` where account=%s and is_cancelled=0 and voucher_no in %s
        group by voucher_type, voucher_no""", (account, tuple(vouchers)), as_dict=True)
    of = lambda doctype: {m.voucher_no for m in moves if m.voucher_type == doctype}
    payments = _by_name("Payment Entry", of("Payment Entry"), ["payment_type", "party_type", "party", "party_name",
        "mode_of_payment", "paid_from", "paid_to", "remarks", f"`{RECEIPT}` as paper", "`المندوب` as rep"])
    claims = _by_name("Expense Claim", of("Expense Claim"), ["employee", "employee_name", "remark"])
    invoices = _by_name("Sales Invoice", of("Sales Invoice"), ["customer", "customer_name", "remarks"])
    journals = _by_name("Journal Entry", of("Journal Entry"), ["user_remark"])

    settled, spent, sides = {}, {}, {}
    if payments:
        for r in frappe.get_all("Payment Entry Reference", filters={"parenttype": "Payment Entry", "parent": ["in", list(payments)]},
                fields=["parent", "reference_name", "allocated_amount"], order_by="idx", limit_page_length=0):
            settled.setdefault(r.parent, []).append(f"{r.reference_name}: {flt(r.allocated_amount, 2):,.2f}")
    if claims:
        for r in frappe.get_all("Expense Claim Detail", filters={"parenttype": "Expense Claim", "parent": ["in", list(claims)]},
                fields=["parent", "expense_type", "sanctioned_amount"], order_by="idx", limit_page_length=0):
            spent.setdefault(r.parent, []).append(f"{r.expense_type}: {flt(r.sanctioned_amount, 2):,.2f}")
    if journals:
        for r in frappe.get_all("Journal Entry Account", filters={"parenttype": "Journal Entry", "parent": ["in", list(journals)],
                "account": ["!=", account]}, fields=["parent", "account", "party_type", "party"], order_by="idx", limit_page_length=0):
            sides.setdefault(r.parent, []).append(r)

    parties = {}
    for rows in sides.values():
        for r in rows:
            if r.party and r.party_type in PARTY_NAME:
                parties.setdefault(r.party_type, set()).add(r.party)
    names = {t: _by_name(t, ids, [f"{PARTY_NAME[t]} as label"]) for t, ids in parties.items()}

    result = {}
    for move in moves:
        payment_type = party_type = party = party_name = None
        lines = []
        if p := payments.get(move.voucher_no):
            payment_type, party_type, party, party_name = p.payment_type, p.party_type, p.party, p.party_name
            if payment_type == "Internal Transfer":
                lines += [["من خزينة", p.paid_from], ["إلى خزينة", p.paid_to]]
            lines += [["طريقة الدفع", p.mode_of_payment], ["رقم الوصل", p.paper], ["المندوب", p.rep],
                      ["سداد", "\n".join(settled.get(p.name, []))], ["البيان", p.remarks]]
        elif c := claims.get(move.voucher_no):
            party_type, party, party_name = "Employee", c.employee, c.employee_name
            lines += [["المصروفات", "\n".join(spent.get(c.name, []))], ["ملاحظات", c.remark]]
        elif i := invoices.get(move.voucher_no):
            party_type, party, party_name = "Customer", i.customer, i.customer_name
            lines += [["ملاحظات", i.remarks]]
        elif j := journals.get(move.voucher_no):
            others = sides.get(j.name, [])
            found = {(r.party_type, r.party) for r in others if r.party}
            if len(found) == 1:
                party_type, party = found.pop()
                row = names.get(party_type, {}).get(party)
                party_name = row.label if row else party
            elif found:
                lines.append(["الأطراف", "\n".join(dict.fromkeys(
                    (names.get(r.party_type, {}).get(r.party) or {}).get("label") or r.party for r in others if r.party))])
            lines += [["الحساب المقابل", "\n".join(dict.fromkeys(r.account for r in others))], ["البيان", j.user_remark]]
        else:
            lines.append(["الطرف المقابل", move.against])
        result[move.voucher_no] = {
            "kind": kind(move.voucher_type, payment_type, party_type, move.amount > 0),
            "party": party, "party_name": party_name or party, "party_label": PARTY_LABEL.get(party_type, "الطرف"),
            "lines": [[label, str(text)] for label, text in lines if text and str(text).strip()],
        }
    return result
