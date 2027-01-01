"""Apologises to the users of the app once the service is back after an outage. Runs every five minutes.

An outage is a restart of the server (a power cut, for one), or the site not answering from outside in two checks in a
row. Nobody can be told while it lasts: the notice leaves when it is over."""
import json
import socket
import time

import frappe
import requests
from frappe.utils import now_datetime

KEY = "red_app_service_watch"
TITLE = "الخدمة متاحة الآن"
BODY = "نعتذر عن تعطل الخدمة منذ قليل. عادت الخدمة إلى العمل، ويمكنكم متابعة استخدام التطبيق."

SETTLED = 180  # A server that has just started may go down again.
FRESH = 3600  # Later than this it is no longer «a while ago».
APART = 3600  # A flickering power line brings one notice, not ten.
DAY = range(7, 23)  # Nobody is woken for it.


def run():
    if not frappe.db.exists("DocType", "Mobile Push Device"):
        return  # A site without the app.
    state, now = json.loads(frappe.db.get_global(KEY) or "{}"), time.time()
    tell = step(state, now, boot_id(), uptime(), reachable(), now_datetime().hour)
    # Kept before anything is sent: a failure later must not repeat the notice.
    frappe.db.set_global(KEY, json.dumps(state))
    frappe.db.commit()
    if tell:
        notify()


def step(state, now, boot, up, answers, hour):
    """Updates `state` and returns whether to tell the users now."""
    if state.get("boot") and state["boot"] != boot:
        state["over"] = now
    state["boot"] = boot
    if not answers:
        state["failed"] = state.get("failed", 0) + 1
        return False
    if state.pop("failed", 0) >= 2:
        state["over"] = now
    if not state.get("over") or up < SETTLED:
        return False
    over = state.pop("over")
    if now - over > FRESH or now - state.get("told", 0) < APART or hour not in DAY:
        return False
    state["told"] = now
    return True


def notify():
    from red_app.fcm import send_notification

    for user in users():
        try:
            send_notification(user, TITLE, BODY)
            frappe.db.commit()
        except Exception:
            frappe.db.rollback()
            frappe.log_error(title="Service notice failed", message=frappe.get_traceback())


def users():
    """Those who have the app on a phone."""
    return frappe.db.sql_list("""select u.name from tabUser u where u.enabled=1 and u.name not in ('Guest', 'Administrator')
        and (ifnull(u.custom_fcm_token, '')<>'' or exists(select 1 from `tabMobile Push Device` d where d.user=u.name))""")


def boot_id():
    with open("/proc/sys/kernel/random/boot_id") as f:
        return f.read().strip()


def uptime():
    with open("/proc/uptime") as f:
        return float(f.read().split()[0])


def reachable():
    """The line to the internet works, and the site answers at its public address."""
    for host in ("1.1.1.1", "8.8.8.8"):
        try:
            socket.create_connection((host, 443), timeout=5).close()
            break
        except OSError:
            continue
    else:
        return False
    try:
        return requests.get(f"https://{frappe.local.site}/api/method/ping", timeout=20).status_code == 200
    except requests.RequestException:
        return False
