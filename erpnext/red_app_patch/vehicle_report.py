"""The report "تقرير مصروفات السيارات": every vehicle expense with its log.

Expenses come from Expense Claim through the site's own permissions, so each
user sees what they may open and nothing else. The Report record only holds
the filters and calls run(); install() writes it.
"""
import pathlib

import frappe
from frappe.utils import flt, getdate, today

REPORT = "تقرير مصروفات السيارات"
FUEL, OIL, SERVICE, OTHER = "بنزين", "زيت", "صيانة", "أخرى"
KINDS = (FUEL, OIL, SERVICE, OTHER)
# "Other vehicle expense" is spelled differently from site to site.
TYPES = {FUEL: FUEL, OIL: OIL, SERVICE: SERVICE,
         "أخرى - مصروف سيارة": OTHER, "أخري - مصروفات سيارة": OTHER, "أخرى - مصروفات سيارة": OTHER}
VIEWS = {"إجمالي لكل سيارة": "vehicle", "إجمالي لكل موظف": "employee_name",
         "إجمالي لكل نوع": "kind", "إجمالي لكل شهر": "month"}

# Stored in each Report record. The period decides the dates, whatever dates an
# old link or bookmark carries; without one, the current month is shown.
SCRIPT = """
today = frappe.utils.getdate()
month = frappe.utils.get_first_day(today)
ranges = {
    "الشهر الحالي": (month, frappe.utils.get_last_day(today)),
    "الشهر السابق": (frappe.utils.add_months(month, -1), frappe.utils.add_days(month, -1)),
    "آخر 3 شهور": (frappe.utils.add_months(month, -2), frappe.utils.get_last_day(today)),
    "السنة الحالية": (today.replace(month=1, day=1), today),
}
period = filters.get("period")
if not period and not filters.get("from_date"):
    period = "الشهر الحالي"
if period in ranges:
    filters.update({"from_date": str(ranges[period][0]), "to_date": str(ranges[period][1])})
data = frappe.call("METHOD", filters=filters)
""".strip()


# ─── Arithmetic (no database) ────────────────────────────────────────────────
def readings(logs):
    """{log name: (previous reading, km since it, km since last refuel)}.

    `logs` are one or more vehicles' logs in order. A first reading has nothing
    before it, so it gives no distance rather than the whole odometer.
    """
    last, last_fuel, result = {}, {}, {}
    for log in logs:
        plate, now = log["license_plate"], flt(log["odometer"])
        before = last.get(plate) or flt(log.get("last_odometer"))
        km = now - before if before and now >= before else None
        refuel = None
        if flt(log.get("fuel_qty")) and now:
            start = last_fuel.get(plate)
            refuel = now - start if start and now > start else None
            last_fuel[plate] = now
        if now:
            last[plate] = now
        result[log["name"]] = (before or None, km, refuel)
    return result


def totals(rows):
    out = {kind: 0.0 for kind in KINDS}
    out.update(amount=0.0, count=len(rows), fuel_qty=0.0, distance=0.0)
    km = litres = 0.0
    for row in rows:
        out[row["kind"]] += flt(row["amount"])
        out["amount"] += flt(row["amount"])
        out["fuel_qty"] += flt(row.get("fuel_qty"))
        out["distance"] += flt(row.get("distance"))
        if row.get("refuel_km") and flt(row.get("fuel_qty")):
            km += row["refuel_km"]
            litres += flt(row["fuel_qty"])
    out["km_per_litre"] = round(km / litres, 2) if litres else None
    # Without a distance there is nothing to divide by.
    out["cost_per_km"] = round(out["amount"] / out["distance"], 2) if out["distance"] else None
    return out


def grouped(rows, key):
    groups = {}
    for row in rows:
        groups.setdefault(row.get(key) or "غير محدد", []).append(row)
    names = sorted(groups) if key == "month" else sorted(groups, key=lambda g: -totals(groups[g])["amount"])
    return [dict(totals(groups[name]), group=name) for name in names]


# ─── Data ────────────────────────────────────────────────────────────────────
def _many(value):
    if isinstance(value, str):
        value = frappe.parse_json(value) if value.startswith("[") else [value]
    return [v for v in value or [] if v]


def _rows(start, end):
    claims = {c.name: c for c in frappe.get_list(
        "Expense Claim", filters={"docstatus": 1, "posting_date": ["between", [start, end]]},
        fields=["name", "posting_date", "employee", "employee_name", "vehicle_log", "mode_of_payment",
                "remark", "status"], order_by="posting_date asc, creation asc", limit_page_length=0)}
    details = frappe.get_all(
        "Expense Claim Detail", filters={"parenttype": "Expense Claim", "parent": ["in", list(claims) or [""]]},
        fields=["parent", "expense_type", "sanctioned_amount", "description"], order_by="parent, idx", limit=0)

    logs = frappe.get_all(
        "Vehicle Log", filters={"docstatus": 1, "date": ["<=", end]},
        fields=["name", "license_plate", "odometer", "last_odometer", "fuel_qty", "price", "date", "employee"],
        order_by="date asc, odometer asc, creation asc", limit=0)
    by_name, distance = {l.name: l for l in logs}, readings(logs)
    services = {}
    for s in frappe.get_all("Vehicle Service", filters={"parenttype": "Vehicle Log"},
                            fields=["parent", "service_item", "expense_amount"], order_by="idx", limit=0):
        services.setdefault(s.parent, []).append(s)
    vehicles = {v.name: v for v in frappe.get_all(
        "Vehicle", fields=["name", "make", "model", "employee"], limit=0)}
    assigned = {}
    for v in vehicles.values():
        if v.employee:
            assigned.setdefault(v.employee, []).append(v.name)

    def add_log(row, log, first):
        row["vehicle"], row["vehicle_source"], row["vehicle_log"] = log.license_plate, "سجل السيارة", log.name
        row["service_item"] = "، ".join(frappe._(s.service_item, lang="ar")
                                        for s in services.get(log.name, []) if s.service_item)
        row["odometer"] = log.odometer or None
        row["last_odometer"], km, refuel = distance.get(log.name, (None, None, None))
        if first:  # One reading, even when its claim has several lines.
            row["distance"], row["refuel_km"] = km, refuel
            if flt(log.fuel_qty):
                row["fuel_qty"], row["fuel_price"] = flt(log.fuel_qty), flt(log.price)
                row["km_per_litre"] = round(refuel / flt(log.fuel_qty), 2) if refuel else None

    rows, seen = [], set()
    for d in details:
        claim = claims[d.parent]
        log = by_name.get(claim.vehicle_log)
        if d.expense_type not in TYPES and not claim.vehicle_log:
            continue
        row = {"posting_date": claim.posting_date, "employee": claim.employee,
               "employee_name": claim.employee_name, "expense_type": d.expense_type,
               "kind": TYPES.get(d.expense_type, OTHER), "amount": flt(d.sanctioned_amount),
               "mode_of_payment": claim.mode_of_payment, "status": frappe._(claim.status, lang="ar"),
               "remark": claim.remark or frappe.utils.strip_html(d.description or ""), "expense_claim": claim.name}
        if log:
            add_log(row, log, log.name not in seen)
            seen.add(log.name)
        elif len(assigned.get(claim.employee, [])) == 1:
            # Oil and the like carry no log; say where the plate came from.
            row["vehicle"], row["vehicle_source"] = assigned[claim.employee][0], "السيارة المخصصة للموظف"
        rows.append(row)

    rows += _logs_without_claims(start, end, by_name, services, add_log)
    for row in rows:
        vehicle = vehicles.get(row.get("vehicle"))
        if vehicle:
            row["vehicle_name"] = " ".join(p for p in (vehicle.make, vehicle.model) if p and "معروف" not in p)
        row["month"] = getdate(row["posting_date"]).strftime("%Y-%m")
    return sorted(rows, key=lambda r: (getdate(r["posting_date"]), r.get("odometer") or 0))


def _logs_without_claims(start, end, by_name, services, add_log):
    """Logs typed directly in ERPNext, which never became an expense claim."""
    if not frappe.has_permission("Vehicle Log", "read"):
        return []
    claimed = set(frappe.get_all("Expense Claim", filters={"vehicle_log": ["is", "set"]},
                                 pluck="vehicle_log", limit=0))
    rows = []
    for name in frappe.get_list("Vehicle Log", filters={"docstatus": 1, "date": ["between", [start, end]]},
                                pluck="name", limit_page_length=0):
        if name in claimed or name not in by_name:
            continue
        log = by_name[name]
        fuel = flt(log.fuel_qty) * flt(log.price)
        service = sum(flt(s.expense_amount) for s in services.get(name, []))
        first = True
        for kind, amount in ((FUEL, fuel), (SERVICE, service)):
            if not amount:
                continue
            row = {"posting_date": log.date, "employee": log.employee, "expense_type": kind, "kind": kind,
                   "employee_name": frappe.db.get_value("Employee", log.employee, "employee_name"),
                   "amount": amount, "status": "سجل سيارة بدون مطالبة"}
            add_log(row, log, first)
            first = False
            rows.append(row)
    return rows


# ─── Report ──────────────────────────────────────────────────────────────────
def _column(fieldname, label, fieldtype="Data", width=110, options=None):
    return dict(fieldname=fieldname, label=label, fieldtype=fieldtype, width=width,
                **({"options": options} if options else {}))


def _detail_columns():
    return [
        _column("posting_date", "التاريخ", "Date", 105),
        _column("vehicle", "السيارة", "Link", 120, "Vehicle"),
        _column("vehicle_name", "الماركة والموديل", width=140),
        _column("employee_name", "الموظف", width=130),
        _column("expense_type", "نوع المصروف", width=130),
        _column("service_item", "بند الصيانة", width=120),
        _column("amount", "المبلغ", "Currency", 115),
        _column("last_odometer", "العداد السابق", "Int", 110),
        _column("odometer", "قراءة العداد", "Int", 110),
        _column("distance", "المسافة (كم)", "Int", 105),
        _column("fuel_qty", "عدد اللترات", "Float", 100),
        _column("fuel_price", "سعر اللتر", "Currency", 100),
        _column("km_per_litre", "كم لكل لتر", "Float", 100),
        _column("mode_of_payment", "الخزينة", "Link", 160, "Mode of Payment"),
        _column("status", "الحالة", width=110),
        _column("remark", "ملاحظات", width=160),
        _column("vehicle_source", "مصدر رقم السيارة", width=150),
        _column("vehicle_log", "سجل السيارة", "Link", 160, "Vehicle Log"),
        _column("expense_claim", "المستند", "Link", 160, "Expense Claim"),
    ]


def _group_columns(view, key):
    return [
        _column("group", view.replace("إجمالي لكل ", ""), width=180),
        _column("count", "عدد المصروفات", "Int", 110),
        *[_column(kind, kind, "Currency", 115) for kind in KINDS],
        _column("amount", "الإجمالي", "Currency", 130),
        _column("distance", "المسافة (كم)", "Int", 110),
        _column("fuel_qty", "عدد اللترات", "Float", 105),
        _column("km_per_litre", "كم لكل لتر", "Float", 105),
        _column("cost_per_km", "تكلفة الكيلو", "Currency", 110),
    ]


def _chart(rows):
    months = grouped(rows, "month")
    if not months:
        return None
    return {"data": {"labels": [m["group"] for m in months],
                     "datasets": [{"name": k, "values": [m[k] for m in months]} for k in KINDS]},
            "type": "bar", "barOptions": {"stacked": 1}, "fieldtype": "Currency",
            "colors": ["#2490ef", "#f8814f", "#48bb74", "#a0aec0"]}


def _cards(total):
    money = [("إجمالي المصروفات", total["amount"], "Blue"), *[(k, total[k], "Grey") for k in KINDS]]
    cards = [{"label": l, "value": v, "datatype": "Currency", "indicator": c} for l, v, c in money]
    cards.append({"label": "عدد اللترات", "value": total["fuel_qty"], "datatype": "Float", "indicator": "Grey"})
    cards.append({"label": "المسافة (كم)", "value": total["distance"], "datatype": "Int", "indicator": "Grey"})
    if total["km_per_litre"]:
        cards.append({"label": "متوسط كم لكل لتر", "value": total["km_per_litre"], "datatype": "Float",
                      "indicator": "Green"})
    return cards


def build(filters):
    end = getdate(filters.get("to_date") or today())
    start = getdate(filters.get("from_date") or end.replace(day=1))
    if start > end:
        frappe.throw("تاريخ البداية بعد تاريخ النهاية.")
    rows = _rows(start, end)
    for field, key in (("vehicle", "vehicle"), ("employee", "employee"), ("expense_type", "kind")):
        chosen = _many(filters.get(field))
        if chosen:
            rows = [r for r in rows if r.get(key) in chosen]
    total = totals(rows)
    view = filters.get("view")
    if view in VIEWS:
        columns, data = _group_columns(view, VIEWS[view]), grouped(rows, VIEWS[view])
        if data:
            data.append(dict(total, group="الإجمالي", is_total=1))
    else:
        columns, data = _detail_columns(), rows
        if data:
            data = [*rows, {"vehicle_name": "الإجمالي", "is_total": 1, "amount": total["amount"],
                            "distance": total["distance"] or None, "fuel_qty": total["fuel_qty"] or None,
                            "km_per_litre": total["km_per_litre"]}]
    return columns, data, None, _chart(rows), _cards(total) if rows else None, True


@frappe.whitelist()
def run(filters=None):
    if not frappe.flags.in_safe_exec:
        frappe.throw("هذه الدالة مخصصة للتقرير", frappe.PermissionError)
    return build(frappe._dict(frappe.parse_json(filters) or {}))


def install():
    doc = frappe.get_doc("Report", REPORT)
    doc.update({
        "report_type": "Script Report", "query": None, "filters": [], "columns": [], "add_total_row": 0,
        "report_script": SCRIPT.replace("METHOD", "red_app.vehicle_report.run"),
        "javascript": pathlib.Path(__file__).with_suffix(".js").read_text(encoding="utf-8"),
    })
    doc.save(ignore_permissions=True)
