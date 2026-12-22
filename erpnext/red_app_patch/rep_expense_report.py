"""The report "تقرير مصروفات المندوبين": every expense that is not a vehicle's.

Any type that is not a vehicle expense is included, so a type added later in
ERPNext shows up by itself. Expense claims are read through the site's own
permissions. The Report record only holds the filters and calls run().
"""
import pathlib

import frappe
from frappe.utils import flt, getdate, today

from red_app.vehicle_report import TYPES as VEHICLE_TYPES
from red_app.vehicle_report import _column, _many

REPORT = "تقرير مصروفات المندوبين"
VIEWS = {"إجمالي لكل مندوب": "employee_name", "إجمالي لكل منطقة": "region",
         "إجمالي لكل نوع": "expense_type", "إجمالي لكل شهر": "month"}
COLORS = ["#2490ef", "#f8814f", "#48bb74", "#ed64a6", "#ecc94b", "#9f7aea", "#38b2ac", "#a0aec0"]


# ─── Arithmetic (no database) ────────────────────────────────────────────────
def types_of(rows):
    """Expense types present, largest first."""
    sums = {}
    for row in rows:
        sums[row["expense_type"]] = sums.get(row["expense_type"], 0) + flt(row["amount"])
    return sorted(sums, key=lambda t: -sums[t])


def totals(rows, types):
    out = {f"type_{i}": 0.0 for i in range(len(types))}
    out.update(amount=0.0, count=len(rows))
    for row in rows:
        out[f"type_{types.index(row['expense_type'])}"] += flt(row["amount"])
        out["amount"] += flt(row["amount"])
    days = {str(row["posting_date"]) for row in rows}
    out["per_day"] = round(out["amount"] / len(days), 2) if days else None
    return out


def grouped(rows, key, types):
    groups = {}
    for row in rows:
        groups.setdefault(row.get(key) or "غير محدد", []).append(row)
    whole = sum(flt(r["amount"]) for r in rows)
    result = []
    for name, members in groups.items():
        line = dict(totals(members, types), group=name)
        line["share"] = round(line["amount"] * 100 / whole, 1) if whole else None
        result.append(line)
    return sorted(result, key=(lambda g: g["group"]) if key == "month" else (lambda g: -g["amount"]))


# ─── Data ────────────────────────────────────────────────────────────────────
def _regions():
    """{employee: region}: the group a rep's Sales Person sits under, or their own group."""
    people = frappe.get_all("Sales Person", fields=["name", "parent_sales_person", "is_group", "employee",
                                                    "custom_user"], limit=0)
    groups = {p.name for p in people if p.is_group and p.parent_sales_person}
    users = {e.user_id: e.name for e in frappe.get_all(
        "Employee", filters={"user_id": ["is", "set"]}, fields=["name", "user_id"], limit=0)}
    result = {}
    for p in people:
        employee = p.employee or users.get(p.custom_user)
        region = p.name if p.name in groups else p.parent_sales_person
        if employee and region in groups:
            result[employee] = region
    return result


def _rows(start, end, with_vehicle):
    claims = {c.name: c for c in frappe.get_list(
        "Expense Claim", filters={"docstatus": 1, "posting_date": ["between", [start, end]]},
        fields=["name", "posting_date", "employee", "employee_name", "vehicle_log", "mode_of_payment",
                "remark", "status"], order_by="posting_date asc, creation asc", limit_page_length=0)}
    names = list(claims) or [""]
    payments = {}
    for p in frappe.get_all("Payment Entry Reference",
                            filters={"reference_doctype": "Expense Claim", "reference_name": ["in", names],
                                     "docstatus": 1}, fields=["reference_name", "parent"], limit=0):
        payments.setdefault(p.reference_name, p.parent)
    regions = _regions()
    rows = []
    for d in frappe.get_all("Expense Claim Detail",
                            filters={"parenttype": "Expense Claim", "parent": ["in", names]},
                            fields=["parent", "expense_type", "sanctioned_amount", "description"],
                            order_by="parent, idx", limit=0):
        claim = claims[d.parent]
        vehicle = bool(claim.vehicle_log) or d.expense_type in VEHICLE_TYPES
        if vehicle and not with_vehicle:
            continue
        rows.append({
            "posting_date": claim.posting_date, "employee": claim.employee,
            "employee_name": claim.employee_name, "region": regions.get(claim.employee),
            "expense_type": d.expense_type, "category": "سيارة" if vehicle else "مندوب",
            "amount": flt(d.sanctioned_amount), "mode_of_payment": claim.mode_of_payment,
            "status": frappe._(claim.status, lang="ar"),
            "remark": claim.remark or frappe.utils.strip_html(d.description or ""),
            "expense_claim": claim.name, "payment_entry": payments.get(claim.name),
            "month": getdate(claim.posting_date).strftime("%Y-%m"),
        })
    return sorted(rows, key=lambda r: getdate(r["posting_date"]))


# ─── Report ──────────────────────────────────────────────────────────────────
def _detail_columns(with_vehicle):
    return [
        _column("posting_date", "التاريخ", "Date", 105),
        _column("employee_name", "المندوب", width=140),
        _column("region", "المنطقة", width=160),
        *([_column("category", "على", width=80)] if with_vehicle else []),
        _column("expense_type", "نوع المصروف", width=150),
        _column("amount", "المبلغ", "Currency", 120),
        _column("remark", "ملاحظات", width=220),
        _column("mode_of_payment", "الخزينة", "Link", 170, "Mode of Payment"),
        _column("status", "الحالة", width=100),
        _column("expense_claim", "المستند", "Link", 160, "Expense Claim"),
        _column("payment_entry", "سند الدفع", "Link", 170, "Payment Entry"),
    ]


def _group_columns(view, types):
    by_type = VIEWS[view] == "expense_type"
    return [
        _column("group", view.replace("إجمالي لكل ", ""), width=180),
        _column("count", "عدد المصروفات", "Int", 110),
        *([] if by_type else [_column(f"type_{i}", t, "Currency", 130) for i, t in enumerate(types)]),
        _column("amount", "الإجمالي", "Currency", 130),
        _column("share", "النسبة", "Percent", 90),
        _column("per_day", "متوسط اليوم", "Currency", 120),
    ]


def _chart(rows, types):
    months = grouped(rows, "month", types)
    return {"data": {"labels": [m["group"] for m in months],
                     "datasets": [{"name": t, "values": [m[f"type_{i}"] for m in months]}
                                  for i, t in enumerate(types)]},
            "type": "bar", "barOptions": {"stacked": 1}, "fieldtype": "Currency",
            "colors": [COLORS[i % len(COLORS)] for i in range(len(types))]}


def _cards(rows, total, types):
    cards = [{"label": "إجمالي المصروفات", "value": total["amount"], "datatype": "Currency", "indicator": "Blue"}]
    cards += [{"label": t, "value": total[f"type_{i}"], "datatype": "Currency", "indicator": "Grey"}
              for i, t in enumerate(types[:5])]
    cards.append({"label": "عدد المندوبين", "value": len({r["employee"] for r in rows}), "datatype": "Int",
                  "indicator": "Grey"})
    return cards


def build(filters):
    end = getdate(filters.get("to_date") or today())
    start = getdate(filters.get("from_date") or end.replace(day=1))
    if start > end:
        frappe.throw("تاريخ البداية بعد تاريخ النهاية.")
    with_vehicle = str(filters.get("with_vehicle") or 0) in ("1", "True")
    rows = _rows(start, end, with_vehicle)
    for field in ("employee", "region", "expense_type"):
        chosen = _many(filters.get(field))
        if chosen:
            rows = [r for r in rows if r.get(field) in chosen]
    types = types_of(rows)
    total = totals(rows, types)
    view = filters.get("view")
    if view in VIEWS:
        columns, data = _group_columns(view, types), grouped(rows, VIEWS[view], types)
        if data:
            data.append(dict(total, group="الإجمالي", share=100, is_total=1))
    else:
        columns, data = _detail_columns(with_vehicle), rows
        if data:
            data = [*rows, {"employee_name": "الإجمالي", "amount": total["amount"], "is_total": 1}]
    if not rows:
        return columns, data, None, None, None, True
    return columns, data, None, _chart(rows, types), _cards(rows, total, types), True


@frappe.whitelist()
def run(filters=None):
    if not frappe.flags.in_safe_exec:
        frappe.throw("هذه الدالة مخصصة للتقرير", frappe.PermissionError)
    return build(frappe._dict(frappe.parse_json(filters) or {}))


def install():
    # Imported here only: a running worker may still hold an older vehicle_report.
    from red_app.vehicle_report import SCRIPT

    doc = frappe.get_doc("Report", REPORT)
    doc.update({
        "report_type": "Script Report", "query": None, "filters": [], "columns": [], "add_total_row": 0,
        "report_script": SCRIPT.replace("METHOD", "red_app.rep_expense_report.run"),
        "javascript": pathlib.Path(__file__).with_suffix(".js").read_text(encoding="utf-8"),
    })
    doc.save(ignore_permissions=True)
