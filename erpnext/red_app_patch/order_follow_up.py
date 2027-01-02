"""Two follow-ups run every ten minutes, both controlled from "Order Follow Up Settings":

1. A Sales Order not fully delivered some days after its delivery date warns the rep, the region
   manager, accounts and the general manager, again and again until it is dealt with.
2. A document waiting for a region manager who is not available goes on to the accounts manager.
"""
import hashlib
from datetime import timedelta
from html import escape

import frappe
from frappe.utils import cint, date_diff, get_datetime, getdate, now_datetime

SETTINGS = "Order Follow Up Settings"
REGION_PENDING = "في انتظار مدير المنطقة"
ACCOUNTS_PENDING = "في انتظار الحسابات"
DOCTYPES = ("Sales Order", "Sales Invoice", "Material Request", "Customer")
REGION_ROLES = {"WF - Region Manager", "Region Manager"}
METHOD, CRON = "red_app.order_follow_up.run", "*/10 * * * *"


def run():
    settings = frappe.get_single(SETTINGS)
    for step in (escalate, warn_late_orders):
        try:
            step(settings)
            frappe.db.commit()
        except Exception:
            frappe.db.rollback()
            frappe.log_error(title=f"Order follow up: {step.__name__} failed")


def occurrence(days_late, after, every):
    """Which warning an order this late is due, from 0, or None before the first."""
    if days_late < after:
        return None
    return (days_late - after) // every if every > 0 else 0


def fill(template, values):
    for key, value in values.items():
        template = template.replace("{" + key + "}", str(value))
    return template


def away(user, today, rows, on_leave, disabled):
    return user in disabled or user in on_leave or any(
        r.user == user and getdate(r.from_date) <= today and (not r.to_date or today <= getdate(r.to_date)) for r in rows)


# ── Late orders ──────────────────────────────────────────────────────────────
def warn_late_orders(settings):
    now = now_datetime()
    if not settings.enabled or now.hour < cint(settings.send_hour):
        return []
    after, every = cint(settings.days_after_delivery), cint(settings.repeat_every_days)
    orders = frappe.db.sql("""select name, owner, company, customer, customer_name, delivery_date
        from `tabSales Order` where delivery_date <= %s and coalesce(skip_delivery_note,0)=0
        and ((docstatus=1 and per_delivered<100 and status not in ('Closed','Completed'))
            or (docstatus=0 and workflow_state like 'في انتظار%%'))""",
        now.date() - timedelta(days=after), as_dict=True)
    sent = []
    for order in orders:
        days = date_diff(now.date(), order.delivery_date)
        number = occurrence(days, after, every)
        if number is None:
            continue
        doc = frappe.get_doc("Sales Order", order.name)
        rep, rep_user = _rep_of(doc)
        values = {"order": order.name, "customer": order.customer_name or order.customer, "days": days,
                  "date": order.delivery_date, "rep": rep}
        title, message = fill(settings.title, values), fill(settings.message, values)
        for user in _recipients(settings, doc, rep_user):
            key = hashlib.sha256(f"late|{order.name}|{order.delivery_date}|{number}|{user}".encode()).hexdigest()
            if frappe.db.exists("Notification Log", {"custom_delivery_key": key}):
                continue
            frappe.get_doc({"doctype": "Notification Log", "type": "Alert", "for_user": user, "subject": title,
                "email_content": f'<div dir="rtl">{escape(message)}</div>', "document_type": "Sales Order",
                "document_name": order.name, "custom_delivery_key": key}).insert(ignore_permissions=True)
            sent.append((order.name, user))
    return sent


def _rep_of(doc):
    name = next((row.sales_person for row in doc.get("sales_team") or [] if row.sales_person), None)
    filters = {"name": name} if name else {"custom_user": doc.owner}
    person = frappe.db.get_value("Sales Person", filters, ["sales_person_name", "custom_user"], as_dict=True)
    if person:
        return person.sales_person_name or name, person.custom_user or doc.owner
    return frappe.db.get_value("User", doc.owner, "full_name") or doc.owner, doc.owner


def _recipients(settings, doc, rep_user):
    from red_app.mobile_notifications import _user_in_company, manager_users

    users = set()
    if settings.notify_rep:
        users.add(rep_user)
    if settings.notify_region_manager:
        users.update(manager_users(rep_user))
    roles = [role for role, on in (("WF - Accounts Manager", settings.notify_accounts),
                                   ("WF - General Manager", settings.notify_general_manager)) if on]
    if roles:
        holders = frappe.get_all("Has Role", filters={"parenttype": "User", "role": ["in", roles]}, pluck="parent")
        users.update(u for u in holders if _user_in_company(u, doc.company))
    return sorted(u for u in users if u and u not in ("Guest", "Administrator")
                  and frappe.db.get_value("User", u, "enabled")
                  and frappe.has_permission("Sales Order", "read", doc, user=u))


# ── Region manager not available ─────────────────────────────────────────────
def escalate(settings):
    if not settings.escalate_enabled:
        return []
    from alex_app.workflows.routing import creator_level
    from red_app.document_path import moves_of, writer

    now, moved = now_datetime(), []
    on_leave = set(frappe.db.sql_list("""select e.user_id from `tabLeave Application` l join tabEmployee e on e.name=l.employee
        where l.docstatus=1 and l.status='Approved' and %s between l.from_date and l.to_date and e.user_id is not null""", now.date()))
    disabled = set(frappe.get_all("User", filters={"enabled": 0}, pluck="name", limit_page_length=0))
    for doctype in DOCTYPES:
        for name in frappe.get_all(doctype, filters={"workflow_state": REGION_PENDING, "docstatus": 0}, pluck="name",
                                   limit_page_length=0):
            doc = frappe.get_doc(doctype, name, for_update=True)
            if doc.workflow_state != REGION_PENDING:
                continue
            # An imported customer belongs to nobody: whoever sent it has the region manager.
            person = writer(doc.owner, moves_of(doctype, name))
            level = creator_level(person)
            if level is None:
                continue
            reason = _reason(settings, doc, person, level, now, on_leave, disabled)
            if reason:
                _to_accounts(doc, reason)
                moved.append((doctype, name))
    return moved


def _reason(settings, doc, person, level, now, on_leave, disabled):
    from red_app.mobile_notifications import manager_users

    managers = {person} if level == "region_manager" else {
        u for u in manager_users(person) if REGION_ROLES.intersection(frappe.get_roles(u))}
    if all(away(u, now.date(), settings.unavailable_managers, on_leave, disabled) for u in managers):
        return "مدير المنطقة غير متاح"
    hours = cint(settings.manager_wait_hours)
    if hours > 0:
        asked = frappe.db.sql("""select max(creation) from `tabWorkflow Action` where status='Open'
            and reference_doctype=%s and reference_name=%s and workflow_state=%s""", (doc.doctype, doc.name, REGION_PENDING))[0][0]
        if now - get_datetime(asked or doc.modified) >= timedelta(hours=hours):
            return f"مدير المنطقة لم يرد خلال {hours} ساعة"
    return None


def _to_accounts(doc, reason):
    """Not an approval, so nothing is signed in the region manager's name: only the turn moves on."""
    from frappe.workflow.doctype.workflow_action.workflow_action import process_workflow_actions

    doc.db_set("workflow_state", ACCOUNTS_PENDING)
    process_workflow_actions(doc, "on_update")
    doc.add_comment("Info", f"{reason}، فانتقلت الموافقة إلى مدير الحسابات.")
    event = hashlib.sha256(repr((doc.doctype, doc.name, str(doc.modified), ACCOUNTS_PENDING)).encode()).hexdigest()
    frappe.enqueue("red_app.field_delivery.dispatch", queue="short", enqueue_after_commit=True, doctype=doc.doctype,
                   name=doc.name, version=str(doc.modified), event_key=event, job_id="field-" + event, deduplicate=True)


def install():
    """bench --site <site> execute red_app.order_follow_up.install"""
    from frappe.core.doctype.scheduled_job_type.scheduled_job_type import insert_single_event

    for name in ("unavailable_region_manager", "order_follow_up_settings"):
        frappe.reload_doc("red_app", "doctype", name)
    if not frappe.db.exists("Singles", {"doctype": SETTINGS, "field": "title"}):
        frappe.new_doc(SETTINGS).save(ignore_permissions=True)
    insert_single_event("Cron", METHOD, CRON)
