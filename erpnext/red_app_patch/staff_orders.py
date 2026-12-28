"""Orders ("الأوامر") from a manager to chosen people, kept in the DocType Staff Order.

Saving an order tells everybody on it at once: the phone's notices, the desk bell and the app's
home screen. A repeating one is told again at its times by run(), every five minutes, and counts
as unseen until opened again. Who may be chosen is worked out here from the session: a region
manager gets the reps below them, a general or accounts manager every enabled user.
"""
import hashlib
from datetime import datetime, time, timedelta
from html import escape

import frappe
from frappe.utils import cint, get_datetime, getdate, now_datetime

DOCTYPE, ROW = "Staff Order", "Staff Order Recipient"
EVERYBODY = {"WF - General Manager", "WF - Accounts Manager", "System Manager"}
REGION = {"WF - Region Manager", "Region Manager"}
WAITING, UNSEEN, SEEN = "لم يُرسل بعد", "لم يُشاهَد بعد", "تمت المشاهدة"
DAYS = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")  # as date.weekday()
DAY_LABELS = {"sat": "السبت", "sun": "الأحد", "mon": "الاثنين", "tue": "الثلاثاء", "wed": "الأربعاء",
              "thu": "الخميس", "fri": "الجمعة"}
TOO_OLD = timedelta(hours=2)  # a time missed for longer, the server having been off, is skipped
METHOD, CRON = "red_app.staff_orders.run", "*/5 * * * *"


# ── Times ────────────────────────────────────────────────────────────────────
def minutes_of(value):
    """Minutes since midnight of a Time value, which Frappe gives as timedelta or text."""
    if isinstance(value, timedelta):
        return int(value.total_seconds()) // 60
    hour, minute = str(value).split(":")[:2]
    hour, minute = int(hour), int(minute)
    if not (0 <= hour < 24 and 0 <= minute < 60):
        raise ValueError(value)
    return hour * 60 + minute


def latest_slot(start, until, every, weekdays, minutes, now):
    """The last moment up to now at which the order was due, looking back to yesterday."""
    for day in (now.date(), now.date() - timedelta(days=1)):
        if day < start or (until and day > until) or (day - start).days % max(every, 1):
            continue
        if weekdays and day.weekday() not in weekdays:
            continue
        passed = [at for at in (datetime.combine(day, time()) + timedelta(minutes=m) for m in minutes) if at <= now]
        if passed:
            return max(passed)
    return None


def schedule_text(repeat, every, weekdays, minutes, until=None):
    if not repeat:
        return "مرة واحدة"
    if weekdays:
        text = "كل " + " و".join(DAY_LABELS[d] for d in DAY_LABELS if DAYS.index(d) in weekdays)
        if every > 1:
            text += f" (كل {every} يوم)"
    else:
        text = "كل يوم" if every <= 1 else "كل يومين" if every == 2 else f"كل {every} يوم"
    clock = [f"{(m // 60 - 1) % 12 + 1}:{m % 60:02d} {'ص' if m < 720 else 'م'}" for m in sorted(minutes)]
    return text + (" الساعة " + " و".join(clock) if clock else "") + (f" حتى {until}" if until else "")


def _weekdays(doc):
    return {i for i, day in enumerate(DAYS) if cint(doc.get(day))}


def _minutes(doc):
    return sorted({minutes_of(row.send_at) for row in doc.times})


def _schedule(doc):
    return (cint(doc.repeat), cint(doc.every_days), _weekdays(doc), _minutes(doc),
            str(doc.start_date or ""), str(doc.until_date or ""))


# ── People ───────────────────────────────────────────────────────────────────
def allowed(user=None):
    """The enabled people this user may send to: [{user, label, job, team}]."""
    user = user or frappe.session.user
    roles = set(frappe.get_roles(user))
    if user == "Guest" or not roles & (EVERYBODY | REGION):
        return []
    from red_app.mobile_activity import FIELDS, in_scope
    from red_app.mobile_notifications import ROLE_LABELS

    people = frappe.get_all("Sales Person", filters={"enabled": 1}, fields=[*FIELDS, "parent_sales_person"],
                            order_by="lft", limit_page_length=0)
    users = {u.name: u.full_name or u.name for u in frappe.get_all(
        "User", filters={"enabled": 1, "user_type": "System User", "name": ["not in", ["Guest", "Administrator", user]]},
        fields=["name", "full_name"], order_by="full_name", limit_page_length=0)}
    if not roles & EVERYBODY:
        mine = {p.custom_user for p in in_scope(people, user, roles)}
        users = {name: label for name, label in users.items() if name in mine}
    held = {}
    for row in frappe.get_all("Has Role", filters={"parenttype": "User", "parent": ["in", list(users) or [""]]},
                              fields=["parent", "role"], limit_page_length=0):
        held.setdefault(row.parent, set()).add(row.role)
    regions = {p.name for p in people if p.is_group and p.parent_sales_person}
    teams = {p.custom_user: next((t for t in (p.name, p.parent_sales_person) if t in regions), "بدون منطقة")
             for p in people if p.custom_user}
    return [{"user": name, "label": label, "team": teams.get(name) or "المكتب",
             "job": next((text for role, text in ROLE_LABELS if role in held.get(name, ())), "موظف")}
            for name, label in users.items()]


@frappe.whitelist()
def people():
    rows = allowed()
    if not rows and not set(frappe.get_roles()) & (EVERYBODY | REGION):
        frappe.throw("إرسال الأوامر متاح للمديرين فقط", frappe.PermissionError)
    return rows


@frappe.whitelist()
@frappe.validate_and_sanitize_search_inputs
def people_query(doctype, txt, searchfield, start, page_len, filters):
    """Choices of the user field on the desk."""
    text = (txt or "").strip().lower()
    rows = [(p["user"], p["label"], p["job"]) for p in allowed()
            if text in p["user"].lower() or text in p["label"].lower()]
    return rows[cint(start):cint(start) + cint(page_len)]


# ── Saving (called by the DocType's controller) ──────────────────────────────
def validate(doc):
    old = doc.get_doc_before_save()
    doc.title, doc.message = (doc.title or "").strip(), (doc.message or "").strip()
    if not doc.title or not doc.message:
        frappe.throw("يرجى كتابة عنوان الأمر ونصه")
    if not doc.recipients:
        frappe.throw("يرجى تحديد مستلمي الأمر")
    before = {row.user: row for row in old.recipients} if old else {}
    choices, seen_users = None, set()
    for row in doc.recipients:
        if row.user in seen_users:
            frappe.throw(f"{row.full_name or row.user} مكرر في القائمة")
        seen_users.add(row.user)
        kept = before.get(row.user)
        if not kept:
            if choices is None:
                choices = {p["user"]: p["label"] for p in allowed()}
            if row.user not in choices:
                frappe.throw(f"{row.full_name or row.user}: الحساب موقوف أو خارج نطاق صلاحيتك",
                             frappe.PermissionError)
            row.full_name = choices[row.user]
        # What happened to the order is only ever written by send() and seen(), so a form opened
        # before somebody saw it does not wipe that out.
        for field in ("full_name", "status", "sent_count", "last_sent", "first_seen", "last_seen"):
            if kept:
                row.set(field, kept.get(field))
            elif field != "full_name":
                row.set(field, WAITING if field == "status" else 0 if field == "sent_count" else None)
    if doc.repeat:
        if not doc.times:
            frappe.throw("يجب تحديد ساعة واحدة على الأقل للأمر المتكرر")
        try:
            minutes = _minutes(doc)
        except ValueError:
            frappe.throw("إحدى الساعات المدخلة غير صحيحة")
        if len(minutes) != len(doc.times):
            frappe.throw("توجد ساعة مكررة")
        if cint(doc.every_days) < 1:
            frappe.throw("يجب أن تكون قيمة «التكرار كل (يوم)» 1 أو أكثر")
        doc.start_date = doc.start_date or now_datetime().date()
        if doc.until_date and getdate(doc.until_date) < getdate(doc.start_date):
            frappe.throw("تاريخ النهاية قبل تاريخ البداية")
        doc.schedule = schedule_text(1, cint(doc.every_days), _weekdays(doc), minutes, doc.until_date)
    else:
        doc.schedule = schedule_text(0, 1, set(), [])
    doc.sender_name = old.sender_name if old else (
        frappe.db.get_value("User", frappe.session.user, "full_name") or frappe.session.user)
    # A new or changed timetable starts from now: times already past today are not made up for.
    changed = not old or (cint(doc.enabled), *_schedule(doc)) != (cint(old.enabled), *_schedule(old))
    doc.last_slot = now_datetime() if changed else old.last_slot
    doc.seen_summary = _summary(doc.recipients)


def saved(doc):
    old = doc.get_doc_before_save()
    names = {row.user for row in doc.recipients}
    before = {row.user for row in old.recipients} if old else set()
    for user in names - before:
        # Lets them open the order itself from the notice, on the desk as well.
        frappe.share.add_docshare(DOCTYPE, doc.name, user, read=1, flags={"ignore_share_permission": True})
    for user in before - names:
        frappe.share.remove(DOCTYPE, doc.name, user, flags={"ignore_share_permission": True, "ignore_permissions": True})
    if not doc.enabled:
        return
    rewritten = old and (old.title, old.message) != (doc.title, doc.message)
    # Those added while the order was stopped have not been told either.
    send(doc, None if not old or rewritten else {r.user for r in doc.recipients if not r.last_sent})


def _summary(rows):
    return f"{sum(row.status == SEEN for row in rows)} من {len(rows)}"


def send(doc, users=None):
    """Tell the people on the order, or only those named, now."""
    now, sent = now_datetime(), []
    for row in doc.recipients:
        if (users is not None and row.user not in users) or not frappe.db.get_value("User", row.user, "enabled"):
            continue
        key = hashlib.sha256(f"staff-order|{doc.name}|{now}|{row.user}".encode()).hexdigest()
        frappe.get_doc({"doctype": "Notification Log", "type": "Alert", "for_user": row.user,
            "subject": f"أمر من {doc.sender_name}: {doc.title}",
            "email_content": f'<div dir="rtl">{escape(doc.message)}</div>', "document_type": DOCTYPE,
            "document_name": doc.name, "custom_delivery_key": key}).insert(ignore_permissions=True)
        row.db_set({"status": UNSEEN, "last_sent": now, "sent_count": cint(row.sent_count) + 1}, update_modified=False)
        sent.append(row.user)
    if sent:
        doc.db_set("seen_summary", _summary(doc.recipients), update_modified=False)
    return sent


# ── Repeating ────────────────────────────────────────────────────────────────
def run():
    for name in frappe.get_all(DOCTYPE, filters={"enabled": 1, "repeat": 1}, pluck="name", limit_page_length=0):
        try:
            repeat(name)
            frappe.db.commit()
        except Exception:
            frappe.db.rollback()
            frappe.log_error(title="Staff order: repeat failed", message=f"{name}\n{frappe.get_traceback()}")


def repeat(name):
    doc, now = frappe.get_doc(DOCTYPE, name, for_update=True), now_datetime()
    if not (doc.enabled and doc.repeat) or not frappe.db.get_value("User", doc.owner, "enabled"):
        return []
    slot = latest_slot(getdate(doc.start_date), getdate(doc.until_date) if doc.until_date else None,
                       cint(doc.every_days), _weekdays(doc), _minutes(doc), now)
    if not slot or (doc.last_slot and slot <= get_datetime(doc.last_slot)):
        return []
    doc.db_set("last_slot", slot, update_modified=False)
    return send(doc) if now - slot <= TOO_OLD else []


# ── The app ──────────────────────────────────────────────────────────────────
def _login():
    user = frappe.session.user
    if user == "Guest":
        frappe.throw("سجّل الدخول أولًا", frappe.PermissionError)
    return user


@frappe.whitelist()
def mine():
    """The orders this user received and those they gave."""
    user = _login()
    received = frappe.db.sql(f"""select o.name, o.title, o.message, o.sender_name, o.enabled, o.schedule,
            r.last_sent, r.first_seen, r.last_seen, r.status=%s seen
        from `tab{ROW}` r join `tab{DOCTYPE}` o on o.name=r.parent and r.parenttype=%s
        where r.user=%s and r.last_sent is not null order by r.last_sent desc limit 100""",
        (SEEN, DOCTYPE, user), as_dict=True)
    given = [_given(frappe.get_doc(DOCTYPE, name)) for name in frappe.get_all(
        DOCTYPE, filters={"owner": user}, order_by="creation desc", pluck="name", limit_page_length=50)]
    return {"can_send": bool(set(frappe.get_roles(user)) & (EVERYBODY | REGION)), "received": received, "given": given}


def _given(doc):
    return {
        "name": doc.name, "title": doc.title, "message": doc.message, "enabled": cint(doc.enabled),
        "repeat": cint(doc.repeat), "schedule": doc.schedule, "creation": doc.creation,
        "every_days": cint(doc.every_days) or 1, "weekdays": [d for d in DAY_LABELS if cint(doc.get(d))],
        "times": [f"{m // 60:02d}:{m % 60:02d}" for m in _minutes(doc)], "until_date": doc.until_date,
        "people": [{"user": r.user, "label": r.full_name or r.user, "status": r.status, "seen": r.status == SEEN,
                    "last_sent": r.last_sent, "last_seen": r.last_seen} for r in doc.recipients],
    }


@frappe.whitelist(methods=["POST"])
def seen(name):
    """The signed-in user opened the order."""
    user = _login()
    frappe.db.get_value(DOCTYPE, name, "name", for_update=True)
    row = frappe.db.get_value(ROW, {"parent": name, "parenttype": DOCTYPE, "user": user},
                              ["name", "status", "first_seen", "last_sent"], as_dict=True)
    if not row or not row.last_sent:
        frappe.throw("هذا الأمر غير موجّه إليك", frappe.PermissionError)
    if row.status != SEEN:
        now = now_datetime()
        frappe.db.set_value(ROW, row.name, {"status": SEEN, "first_seen": row.first_seen or now, "last_seen": now},
                            update_modified=False)
        rows = frappe.get_all(ROW, filters={"parent": name, "parenttype": DOCTYPE}, fields=["status"], limit_page_length=0)
        frappe.db.set_value(DOCTYPE, name, "seen_summary", _summary(rows), update_modified=False)
        for log in frappe.get_all("Notification Log", filters={"for_user": user, "document_type": DOCTYPE,
                                  "document_name": name, "read": 0}, pluck="name", limit_page_length=0):
            frappe.db.set_value("Notification Log", log, "read", 1, update_modified=False)
    return {"seen": True}


@frappe.whitelist(methods=["POST"])
def save(data):
    """Create an order from the phone, or change one of the user's own."""
    _login()
    data = frappe.parse_json(data)
    if not isinstance(data, dict):
        frappe.throw("بيانات الأمر غير صحيحة")
    if data.get("name"):
        doc = frappe.get_doc(DOCTYPE, data["name"], for_update=True)
        doc.check_permission("write")
    else:
        key = str(data.get("request_key") or "")[:140] or None
        # The phone sends again when the first answer was lost on the way.
        made = key and frappe.db.get_value(DOCTYPE, {"request_key": key, "owner": frappe.session.user})
        if made:
            return _given(frappe.get_doc(DOCTYPE, made))
        doc = frappe.new_doc(DOCTYPE)
        doc.request_key = key
        doc.enabled = 1
    doc.title, doc.message = data.get("title"), data.get("message")
    doc.repeat, doc.every_days = cint(data.get("repeat")), cint(data.get("every_days")) or 1
    doc.until_date = data.get("until_date") or None
    for day in DAYS:
        doc.set(day, int(day in (data.get("weekdays") or [])))
    doc.set("times", [{"send_at": f"{at}:00"} for at in data.get("times") or []])
    users = list(dict.fromkeys(data.get("users") or []))
    doc.set("recipients", [row for row in doc.recipients if row.user in users])
    for user in users:
        if user not in {row.user for row in doc.recipients}:
            doc.append("recipients", {"user": user})
    doc.save()
    return _given(doc)


@frappe.whitelist(methods=["POST"])
def set_enabled(name, enabled):
    """Stop an order, or start it again."""
    _login()
    doc = frappe.get_doc(DOCTYPE, name, for_update=True)
    doc.check_permission("write")
    doc.enabled = cint(enabled)
    doc.save()
    return _given(doc)


def install():
    """bench --site <site> execute red_app.staff_orders.install"""
    from frappe.core.doctype.scheduled_job_type.scheduled_job_type import insert_single_event
    from frappe.translate import clear_cache

    for name in ("staff_order_time", "staff_order_recipient", "staff_order"):
        frappe.reload_doc("red_app", "doctype", name)
    # The wording of the first orders, before it was made formal.
    for old, new in (("لسه ماشافهاش", UNSEEN), ("شافها", SEEN)):
        frappe.db.sql(f"update `tab{ROW}` set status=%s where status=%s", (new, old))
    # The reps' menu is kept in alex_app, which lists الأوامر in it.
    if "alex_app" in frappe.get_installed_apps():
        from alex_app.navigation import set_reps_menu

        set_reps_menu()
    insert_single_event("Cron", METHOD, CRON)
    clear_cache()
