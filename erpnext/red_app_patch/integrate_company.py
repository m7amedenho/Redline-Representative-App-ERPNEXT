"""Puts company_choice into the red_app modules that need a company. Run once in the package folder; each
replacement must match exactly once, or nothing at all is written."""
from pathlib import Path

EDITS = {
    "field_operations.py": [
        ('''    user = frappe.session.user
    rows = frappe.get_all("Employee", filters={"status": "Active", "user_id": user}, pluck="company", limit_page_length=2)
    if len(rows) == 1:
        return rows[0]
    allowed = frappe.get_list("Company", pluck="name", limit_page_length=2)
    if len(allowed) == 1:
        return allowed[0]
    frappe.throw("تعذر تحديد الشركة. راجع ربط الموظف بالشركة.")
''', '''    from red_app.company_choice import current
    return current() or frappe.throw("تعذر تحديد الشركة. راجع ربط الموظف بالشركة.")
'''),
        ('''    draft = collection_draft(data.get("party"))
''', '''    # A receipt kept offline belongs to the company it was written in, whatever is picked now.
    frappe.flags.red_company = data.get("company")
    draft = collection_draft(data.get("party"))
'''),
    ],
    "mobile_team.py": [
        ('''    if not employee:
        frappe.throw("اربط حساب المدير بموظف نشط وشركة لعرض الفريق")
    company = employee.company
''', '''    company = employee.company if employee else None
    if not employee and user == frappe.session.user and roles.intersection({"WF - General Manager", "System Manager"}):
        from red_app.company_choice import current
        company = current()
    if not company:
        frappe.throw("اربط حساب المدير بموظف نشط وشركة لعرض الفريق")
'''),
    ],
    "api.py": [
        ('''    company = (
        company
        or frappe.defaults.get_user_default("Company")
''', '''    from red_app.company_choice import picked
    company = (
        company
        or picked()
        or frappe.defaults.get_user_default("Company")
'''),
    ],
    "mobile_activity.py": [
        ('''            "users": tuple(by_user) or ("",), "limit": LIMIT + 1}
''', '''            "users": tuple(by_user) or ("",), "limit": LIMIT + 1, "company": picked() or ""}
'''),
        ('''    start, end = getdate(from_date), getdate(to_date)
    if start > end or (end - start).days > 366:
''', '''    from red_app.company_choice import picked

    start, end = getdate(from_date), getdate(to_date)
    if start > end or (end - start).days > 366:
'''),
        ('''        and p.posting_date between %(start)s and %(end)s
''', '''        and p.posting_date between %(start)s and %(end)s
        and (%(company)s='' or p.company=%(company)s)
'''),
        ('''        and i.posting_date between %(start)s and %(end)s
''', '''        and i.posting_date between %(start)s and %(end)s
        and (%(company)s='' or i.company=%(company)s)
'''),
    ],
}


def integrate(folder="."):
    ready = {}
    for name, edits in EDITS.items():
        path = Path(folder) / name
        text = path.read_text(encoding="utf8")
        for old, new in edits:
            if text.count(old) != 1:
                raise SystemExit(f"{name}: found {text.count(old)} times: {old[:60]!r}")
            text = text.replace(old, new)
        compile(text, name, "exec")
        ready[path] = text
    for path, text in ready.items():
        path.write_text(text, encoding="utf8", newline="\n")
        print("changed", path)


if __name__ == "__main__":
    integrate()
