"""Tells a rep, and their region manager, when the office takes money out of
the rep's treasury or goods out of the rep's car warehouse.

Called by Server Scripts (see install) after a Journal Entry, Payment Entry or
Stock Entry is submitted or cancelled. What the rep did themself is no news to
them. It never stops the document: a failure here is only logged.
"""
import hashlib

import frappe
from frappe.utils import flt, fmt_money, formatdate

DOCTYPES = ("Journal Entry", "Payment Entry", "Stock Entry")
EVENTS = {"submit": "After Submit", "cancel": "After Cancel"}
TAKEN_PURPOSES = ("Material Transfer", "Material Issue")


# ─── What was taken (no database) ────────────────────────────────────────────
def money_taken(lines, owners):
    """{user: (total, own accounts, other accounts)} from (account, debit, credit) lines.

    Net per rep, so moving money between a rep's own cash and bank is nothing.
    """
    result = {}
    for user in {u for account, _, _ in lines for u in owners.get(account, ())}:
        mine = [line for line in lines if user in owners.get(line[0], ())]
        total = round(sum(flt(c) - flt(d) for _, d, c in mine), 2)
        if total > 0:
            sources = list(dict.fromkeys(a for a, d, c in mine if flt(c) > flt(d)))
            targets = list(dict.fromkeys(a for a, d, c in lines
                                         if user not in owners.get(a, ()) and flt(d) > flt(c)))
            result[user] = (total, sources, targets)
    return result


def goods_taken(rows, cars):
    """{user: rows} for rows leaving a rep's car for anywhere but that same car."""
    result = {}
    for row in rows:
        user = cars.get(row.get("s_warehouse"))
        if user and cars.get(row.get("t_warehouse")) != user:
            result.setdefault(user, []).append(row)
    return result


def item_list(rows, limit):
    totals = {}
    for row in rows:
        key = (row.get("item_name") or row.get("item_code"), row.get("uom") or "")
        totals[key] = totals.get(key, 0) + flt(row.get("qty"))
    parts = [f"{name} ({qty:g} {uom})".replace(" )", ")") for (name, uom), qty in totals.items()]
    extra = len(parts) - limit
    return "، ".join(parts[:limit]) + (f" و{extra} غيرهم" if extra > 0 else "")


# ─── Who owns what ───────────────────────────────────────────────────────────
def _reps():
    rows = frappe.get_all("Sales Person", filters={"enabled": 1, "custom_user": ["is", "set"]},
                          fields=["name", "custom_user", "custom_car_warehouse", "employee"], limit=0)
    return [r for r in rows if frappe.db.get_value("User", r.custom_user, "enabled")]


def _treasury_owners(reps):
    by_user = {r.custom_user for r in reps}
    by_employee = {r.employee: r.custom_user for r in reps if r.employee}
    owned = {}
    for row in frappe.get_all("Treasury Allowed User", {"parenttype": "Treasury"}, ["parent", "user"], limit=0):
        if row.user in by_user:
            owned.setdefault(row.parent, set()).add(row.user)
    for row in frappe.get_all("Treasury Employee", {"parenttype": "Treasury"}, ["parent", "employee"], limit=0):
        if row.employee in by_employee:
            owned.setdefault(row.parent, set()).add(by_employee[row.employee])
    accounts = {}
    for row in frappe.get_all("Treasury", {"is_group": 0, "account": ["is", "set"]}, ["name", "account"], limit=0):
        if row.name in owned:
            accounts.setdefault(row.account, set()).update(owned[row.name])
    return accounts


def _money_lines(doc):
    if doc.doctype == "Journal Entry":
        if doc.voucher_type == "Opening Entry" or doc.is_opening == "Yes":
            return []
        return [(r.account, r.debit, r.credit) for r in doc.accounts]
    if doc.payment_type not in ("Pay", "Internal Transfer"):
        return []
    return [(doc.paid_from, 0, doc.base_paid_amount), (doc.paid_to, doc.base_received_amount, 0)]


def _account(name):
    return frappe.db.get_value("Account", name, "account_name") or name


def _warehouse(name):
    return (name and frappe.db.get_value("Warehouse", name, "warehouse_name")) or name or ""


# ─── Messages ────────────────────────────────────────────────────────────────
def plan(doc, event, actor):
    """[(user, subject, body, person)], person being whose custody it is."""
    from red_app.mobile_notifications import manager_users

    reps = _reps()
    names = {r.custom_user: r.name for r in reps}
    undone = event == "cancel"
    facts = {}
    if doc.doctype == "Stock Entry":
        if doc.purpose not in TAKEN_PURPOSES:
            return []
        cars = {r.custom_car_warehouse: r.custom_user for r in reps if r.custom_car_warehouse}
        for user, rows in goods_taken([r.as_dict() for r in doc.items], cars).items():
            to = "، ".join(dict.fromkeys(_warehouse(r.t_warehouse) for r in rows if r.t_warehouse))
            what = "إلغاء سحب بضاعة" if undone else "تم سحب بضاعة"
            facts[user] = (f"{what} من مخزن سيارتك", f"{what} من مخزن سيارة {names[user]}",
                           item_list(rows, 2), f"الأصناف: {item_list(rows, 15)}", to)
    else:
        currency = frappe.get_cached_value("Company", doc.company, "default_currency")
        symbol = frappe.db.get_value("Currency", currency, "symbol") or currency
        for user, (total, own, other) in money_taken(_money_lines(doc), _treasury_owners(reps)).items():
            what = "إلغاء سحب فلوس" if undone else "تم سحب فلوس"
            source = "، ".join(_account(a) for a in own)
            facts[user] = (f"{what} من خزينتك", f"{what} من خزينة {names[user]}",
                           f"{fmt_money(total, precision=2)} {symbol}", f"من: {source}",
                           "، ".join(_account(a) for a in other))

    date = formatdate(doc.posting_date, "dd-MM-yyyy")
    messages = []
    for user, (mine, theirs, short, detail, to) in facts.items():
        if user == actor:
            continue  # The rep's own expense or transfer: nobody took anything.
        body = " — ".join(p for p in (short if doc.doctype != "Stock Entry" else "", detail,
                                      f"إلى: {to}" if to else "", f"التاريخ: {date}", doc.name) if p)
        messages.append((user, f"{mine} • {short} • {doc.name}", body, user))
        for manager in manager_users(user):
            if manager not in (user, actor) and frappe.db.get_value("User", manager, "enabled"):
                messages.append((manager, f"{theirs} • {short} • {doc.name}", body, user))
    return messages


def _save(doc, event, user, subject, body, person):
    from red_app.field_delivery import digest

    key = digest("custody", doc.doctype, doc.name, event, person, user)
    if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
        return
    # The rep cannot open these documents, so the notice itself says it all.
    values = {"subject": subject, "email_content": body, "custom_delivery_key": key,
              "custom_field_pending": 0, "document_type": None, "document_name": None}
    # A transfer naming the rep is announced as goods to receive, even when it
    # leaves the rep's car. Correct that notice instead of adding a second one.
    wrong = doc.doctype == "Stock Entry" and user == person and frappe.db.get_value(
        "Notification Log", {"custom_delivery_key": digest("incoming", doc.name, user)}, "name")
    if wrong and event == "submit":
        frappe.db.set_value("Notification Log", wrong, values, update_modified=False)
        return
    frappe.get_doc(dict(values, doctype="Notification Log", type="Alert", for_user=user)).insert(
        ignore_permissions=True)


@frappe.whitelist()
def notify(doctype, name, event):
    if not frappe.flags.in_safe_exec:
        frappe.throw("هذه الدالة مخصصة لأتمتة النظام", frappe.PermissionError)
    if doctype not in DOCTYPES or event not in EVENTS:
        return
    frappe.db.savepoint("custody_notice")
    try:
        doc = frappe.get_doc(doctype, name)
        for message in plan(doc, event, frappe.session.user):
            _save(doc, event, *message)
    except Exception:
        frappe.db.rollback(save_point="custody_notice")
        frappe.log_error(title="Custody notice failed", message=f"{doctype} {name}\n{frappe.get_traceback()}")


def install():
    """Creates the six Server Scripts. Disabling them in ERPNext stops the notices."""
    for doctype in DOCTYPES:
        for event, label in EVENTS.items():
            name = f"Custody notice - {doctype} - {label}"
            if frappe.db.exists("Server Script", name):
                continue
            frappe.get_doc({
                "doctype": "Server Script", "name": name, "script_type": "DocType Event",
                "reference_doctype": doctype, "doctype_event": label, "disabled": 0,
                "script": f'frappe.call("red_app.custody_notices.notify", doctype=doc.doctype, '
                          f'name=doc.name, event="{event}")',
            }).insert(ignore_permissions=True)
