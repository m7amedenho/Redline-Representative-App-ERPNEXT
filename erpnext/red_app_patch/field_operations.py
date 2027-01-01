"""Site-specific mobile operations. All queries use the current session."""
from datetime import date
from decimal import Decimal
import re

import frappe
from frappe.utils import flt, cint
from werkzeug.exceptions import HTTPException
from werkzeug.wrappers import Response

ADVANCE = "custom_keep_as_advance"
SITE = "nahda.alexasfor.com"
MANAGERS = {"WF - Region Manager", "Region Manager"}
FIELD = MANAGERS | {"WF - Sales Rep", "Field Sales Rep"}
FIELD_ALLOWED_PREFIXES = {"api", "assets", "files", "private", "socket.io"}
FIELD_ALLOWED_PAGES = {"login", "logout", "update-password", "favicon.ico", "robots.txt"}


def field_user(user):
    if user in ("Guest", "Administrator"):
        return False
    roles = set(frappe.get_roles(user))
    return bool(roles & FIELD and not roles & {"System Manager", "WF - General Manager", "WF - Accounts Manager"})


def guard_desk():
    if frappe.local.site != SITE:
        return
    request = frappe.local.request
    path = request.path.strip("/").lower()
    first = path.split("/")[0]
    # Field users only use the mobile app: allow its API, static/file serving and
    # auth pages; every other page (desk, /, /me, /apps, website, printview...) is blocked.
    if first in FIELD_ALLOWED_PREFIXES or path in FIELD_ALLOWED_PAGES:
        return
    if not field_user(frappe.session.user):
        return
    csrf_token = frappe.sessions.get_csrf_token()
    html = """<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Red ERP</title><style>
    body{font:18px sans-serif;text-align:center;margin:15vh auto;padding:0 16px;max-width:420px}
    a,button{display:block;box-sizing:border-box;width:100%;margin:12px 0;padding:12px;border-radius:8px;
    font:inherit;text-decoration:none;cursor:pointer}
    a{background:#b91c1c;border:1px solid #b91c1c;color:#fff}
    button{background:#fff;border:1px solid #999;color:#222}
    #error{color:#b91c1c}</style><body>
    <h1>Red ERP</h1><p>حسابك مخصص لتطبيق الموبايل.</p>
    <a href="redapp://home">فتح التطبيق</a>
    <button type="button" id="logout">تسجيل الخروج</button>
    <p id="error" role="alert" hidden>تعذر تسجيل الخروج. يرجى المحاولة مرة أخرى.</p>
    <p>إذا لم يكن التطبيق مثبتًا، فاطلب نسخة الشركة من المكتب.</p>
    <script>
    document.getElementById('logout').onclick = function () {
      var button = this, error = document.getElementById('error');
      button.disabled = true; error.hidden = true;
      fetch('/api/method/logout', {method: 'POST', credentials: 'same-origin',
        headers: {'X-Frappe-CSRF-Token': __CSRF__}})
        .then(function (r) { if (!r.ok) throw r; location.replace('/login'); })
        .catch(function () { button.disabled = false; error.hidden = false; });
    };
    if (/Android/i.test(navigator.userAgent)) location.href='redapp://home';
    </script></body></html>""".replace("__CSRF__", frappe.as_json(csrf_token))
    raise HTTPException(response=Response(html, status=403, content_type="text/html; charset=utf-8",
                                         headers={"Cache-Control": "private, no-store"}))


def _company():
    from red_app.company_choice import current
    return current() or frappe.throw("تعذر تحديد الشركة. راجع ربط الموظف بالشركة.")


def _reps(user):
    result = set(frappe.get_all("Sales Person", filters={"custom_user": user, "enabled": 1}, pluck="name"))
    if set(frappe.get_roles(user)) & MANAGERS and frappe.db.exists("Employee",{"user_id":user,"status":"Active"}):
        from red_app.mobile_team import team_scope
        _, members = team_scope(user)
        result.update(r.name for r in members)
    return result


def _allowed_customers(user=None):
    user = user or frappe.session.user
    if not field_user(user):
        return None
    reps = _reps(user)
    if not reps:
        return set()
    if set(frappe.get_roles(user)) & MANAGERS:
        managed=frappe.db.sql("""select distinct leaf.custom_sales_person from tabTerritory parent
          join tabTerritory leaf on leaf.lft>=parent.lft and leaf.rgt<=parent.rgt
          where parent.territory_manager in %s and leaf.custom_sales_person is not null""",(tuple(reps),),pluck=True)
        reps.update(x for x in managed if x)
    return set(frappe.db.sql("""select c.name from tabCustomer c
        join tabTerritory t on t.name=c.territory
        where t.custom_sales_person in %(reps)s or
        (coalesce(t.custom_sales_person,'')='' and exists (
        select 1 from `tabSales Team` s where s.parent=c.name and s.parenttype='Customer'
        and s.sales_person in %(reps)s))""", {"reps": tuple(reps)}, pluck=True))


def _check_customer(customer):
    if not isinstance(customer, str) or not customer:
        frappe.throw("اختر العميل")
    allowed = _allowed_customers()
    if allowed is not None and customer not in allowed:
        frappe.throw("العميل خارج نطاقك الحالي", frappe.PermissionError)
    if not frappe.get_list("Customer", filters={"name": customer}, pluck="name", limit_page_length=1):
        frappe.throw("لا توجد صلاحية للعميل", frappe.PermissionError)


@frappe.whitelist()
def customer_scope():
    allowed = _allowed_customers()
    return {"restricted": allowed is not None, "customers": sorted(allowed or [])}


@frappe.whitelist()
def collection_draft(customer):
    _check_customer(customer)
    frappe.has_permission("Payment Entry", "create", throw=True)
    from erpnext.accounts.party import get_party_account
    company = _company()
    account = get_party_account("Customer", customer, company)
    if not account:
        frappe.throw("لم يتم تحديد حساب العميل")
    return dict(doctype="Payment Entry", payment_type="Receive", company=company,
                party_type="Customer", party=customer, paid_from=account, posting_date=frappe.utils.today())


@frappe.whitelist(methods=["POST"])
def collect(payload):
    data = frappe.parse_json(payload)
    if not isinstance(data,dict):
        frappe.throw("بيانات غير صحيحة")
    key = data.get("custom_mobile_receipt_key")
    if not isinstance(key, str) or not re.fullmatch("[a-f0-9]{48}", key):
        frappe.throw("رقم التحصيل غير صالح")
    # A receipt kept offline belongs to the company it was written in, whatever is picked now.
    frappe.flags.red_company = data.get("company")
    draft = collection_draft(data.get("party"))
    existing = frappe.db.get_value("Payment Entry", {"custom_mobile_receipt_key": key}, "name", for_update=True)
    if existing:
        saved = frappe.get_doc("Payment Entry", existing)
        if (saved.owner != frappe.session.user or saved.docstatus != 1 or saved.party != draft["party"]
                or saved.company != draft["company"] or saved.paid_to != data.get("paid_to")
                or Decimal(str(saved.paid_amount)) != Decimal(str(data.get("paid_amount")))):
            frappe.throw("طلب سابق يحتاج مراجعة", frappe.PermissionError)
        return {"name": saved.name}
    if draft["company"] != data.get("company"):
        frappe.throw("الشركة تغيرت. راجع التحصيل")
    for field in ("paid_to", "mode_of_payment"):
        if not isinstance(data.get(field), str) or not data[field]:
            frappe.throw("اختر الخزنة وطريقة الدفع")
    treasury = frappe.db.get_value("Treasury", {"company": draft["company"], "account": data["paid_to"],
                                            "mode_of_payment": data["mode_of_payment"], "is_group": 0}, "name")
    if not treasury:
        frappe.throw("خزنة غير صالحة")
    box=frappe.get_doc("Treasury", treasury)
    box.check_permission("read")
    if field_user(frappe.session.user):
        employee=frappe.db.get_value("Employee",{"user_id":frappe.session.user,"status":"Active"})
        if not (employee and any(r.employee==employee for r in box.get("linked_employees",[]))
                or any(r.user==frappe.session.user for r in box.get("allowed_users",[]))):
            frappe.throw("الخزنة غير مخصصة لك",frappe.PermissionError)
    amount = Decimal(str(data["paid_amount"]))
    if not amount.is_finite() or amount <= 0 or amount != Decimal(str(data["received_amount"])):
        frappe.throw("راجع مبلغ التحصيل")
    doc = receipt_document(draft)
    for field in ("paid_amount", "received_amount", "mode_of_payment", "paid_to",
                  "custom_رقم_الإيصال_الورقي", "custom_mobile_receipt_key"):
        doc.set(field, data.get(field))
    individual=frappe.db.get_value("Sales Person",{"enabled":1,"is_group":0,"custom_user":frappe.session.user},"name")
    if doc.meta.has_field("المندوب") and individual:
        doc.set("المندوب",individual)
    # References are optional: auto_settle spreads what is left of the amount over
    # the oldest debts, unless the rep marks the receipt as an advance.
    if doc.meta.has_field(ADVANCE):
        doc.set(ADVANCE, cint(data.get(ADVANCE)))
    doc.flags.accept_rest = True
    refs = data.get("references") or []
    if not isinstance(refs, list):
        frappe.throw("بيانات غير صحيحة")
    if data.get("custom_for_invoice"):
        from red_app.invoice_settlement import keep_for

        refs = keep_for(doc, data["custom_for_invoice"], references(data["party"]))
    allocated = Decimal(0)
    if refs:
        permitted={(r["voucher_type"],r["voucher_no"],r.get("payment_term") or "") for r in references(data["party"])}
        for ref in refs:
            if (ref.get("reference_doctype"),ref.get("reference_name"),ref.get("payment_term") or "") not in permitted:
                frappe.throw("تغيرت المديونية أو الصلاحيات. حدّث كشف العميل.")
            if ref.get("reference_doctype") not in ("Journal Entry", "Sales Invoice", "Sales Order", "Payment Entry"):
                frappe.throw("نوع مستند غير مدعوم")
            share = Decimal(str(ref.get("allocated_amount") or 0))
            if not share.is_finite() or share <= 0:
                frappe.throw("راجع توزيع المبلغ على الفواتير")
            allocated += share
            doc.append("references", {k: ref.get(k) for k in ("reference_doctype","reference_name","allocated_amount","payment_term")})
    if allocated > amount:
        frappe.throw("المبلغ الموزع أكبر من المحصل")
    doc.insert()
    # The whole received amount must be accounted for: allocated to the
    # chosen documents plus the unallocated advance, with no difference.
    booked = Decimal(str(doc.total_allocated_amount or 0)) + Decimal(str(doc.unallocated_amount or 0))
    if doc.difference_amount or abs(booked - amount) > Decimal("0.01") or (doc.unallocated_amount or 0) < 0:
        frappe.throw("تأكد من توزيع المبلغ بالكامل")
    doc.submit()
    return {"name": doc.name}


def ledger_order(newest_first):
    way = "desc" if cint(newest_first) else "asc"
    return f"posting_date {way}, creation {way}, name {way}"


def add_balances(rows, closing, skipped):
    """The balance after each movement, counted back from the closing one: newest first, it cannot be added up."""
    balance = closing - sum(r.debit-r.credit for r in skipped)
    for row in rows:
        row.balance = round(balance, 2)
        balance -= row.debit-row.credit


@frappe.whitelist()
def ledger(start, end, customer=None, account=None, offset=0, newest_first=0):
    if bool(customer) == bool(account):
        frappe.throw("حدد العميل أو الحساب")
    start, end = date.fromisoformat(start), date.fromisoformat(end)
    if start > end or cint(offset) < 0:
        frappe.throw("الفترة غير صحيحة")
    if customer:
        _check_customer(customer)
        company = _company()
        scope = {"party_type": "Customer", "party": customer}
    else:
        if not isinstance(account, str):
            frappe.throw("الحساب غير صحيح")
        options = frappe.get_list("Treasury", filters={"account":account,"is_group":0}, fields=["name","company"], limit_page_length=1)
        if not options:
            frappe.throw("الخزنة خارج صلاحياتك", frappe.PermissionError)
        frappe.get_doc("Treasury", options[0].name).check_permission("read")
        company = options[0].company
        scope = {"account": account}
    scope.update(company=company, is_cancelled=0)
    period = dict(scope, posting_date=["between",[start,end]])
    def totals(filters):
        rows = frappe.get_list("GL Entry", filters=filters,
            fields=[{"SUM":"debit","as":"dr"},{"SUM":"credit","as":"cr"}],limit_page_length=1)
        return (rows[0].dr or 0, rows[0].cr or 0) if rows else (0,0)
    before_dr,before_cr = totals(dict(scope,posting_date=["<",start]))
    dr,cr = totals(period)
    opening = before_dr-before_cr
    rows = frappe.get_list("GL Entry", filters=period, fields=["name","posting_date","voucher_type",
        "voucher_no","against","debit","credit","remarks"],order_by=ledger_order(newest_first),
        limit_start=cint(offset),limit_page_length=51)
    if cint(newest_first):
        skipped = frappe.get_list("GL Entry", filters=period, fields=["debit","credit"],
            order_by=ledger_order(1), limit_page_length=cint(offset)) if cint(offset) else []
        add_balances(rows, opening+dr-cr, skipped)
    return dict(company=company, opening=opening,debit=dr,credit=cr,closing=opening+dr-cr,
                rows=rows[:50], more=len(rows)>50)


@frappe.whitelist()
def due():
    company = _company()
    allowed = _allowed_customers()
    filters = {"company":company,"docstatus":1,"outstanding_amount":[">",0]}
    if allowed is not None:
        if not allowed:
            return []
        filters["customer"]=["in",sorted(allowed)]
    fields=["name","customer","customer_name","outstanding_amount","currency","due_date","territory"]
    invoices = frappe.get_list("Sales Invoice",filters=filters,fields=fields,limit_page_length=0,order_by="due_date asc,name asc")
    if allowed is not None:
        # Migrated balances have no Sales Team. Expose only collection fields
        # for customers in both current assignment and ERP customer permissions.
        frappe.has_permission("Sales Invoice","read",throw=True)
        frappe.has_permission("Payment Entry","create",throw=True)
        readable=frappe.get_list("Customer",filters={"name":["in",sorted(allowed)]},
             fields=["name","territory","customer_name"],limit_page_length=0)
        customers={r.name:r for r in readable}
        invoices=[r for r in invoices if r.customer in customers]
        seen={r.name for r in invoices}
        if customers:
            migrated=frappe.get_all("Sales Invoice",filters=dict(filters,customer=["in",list(customers)],is_opening="Yes"),fields=fields)
            links=frappe.get_list("GL Entry",filters={"company":company,"party_type":"Customer","party":["in",list(customers)],"is_cancelled":0,"voucher_type":"Sales Invoice"},fields=["party","voucher_no"],limit_page_length=0)
            permitted={(x.party,x.voucher_no) for x in links}
            for inv in migrated:
                if inv.name not in seen and (inv.customer,inv.name) in permitted:
                    inv.summary_only=True
                    invoices.append(inv)
        for inv in invoices:
            inv.territory=customers[inv.customer].territory
            inv.customer_name=customers[inv.customer].customer_name
    schedules = {}
    if invoices:
        for row in frappe.get_all("Payment Schedule", filters={"parenttype":"Sales Invoice","parent":["in",[i.name for i in invoices]]},
                fields=["parent","due_date","outstanding","payment_term"],order_by="due_date asc"):
            if row.outstanding and row.outstanding>0:
                schedules.setdefault(row.parent,[]).append(row)
    result=[]
    for inv in invoices:
        parts=schedules.get(inv.name,[])
        if not parts or round(sum(r.outstanding for r in parts)-inv.outstanding_amount,2)!=0:
            parts=[frappe._dict(due_date=inv.due_date,outstanding=inv.outstanding_amount)]
        for part in parts:
            result.append(dict(name=inv.name,customer=inv.customer,customerLabel=inv.customer_name or inv.customer,
                dueDate=part.due_date,outstandingAmount=part.outstanding,currency=inv.currency,territory=inv.territory,
                summaryOnly=bool(inv.get("summary_only")),term=part.get("payment_term")))
    return result



CREATES = {"Sales Order", "Sales Invoice", "Material Request", "Customer Visit", "Customer"}


def assigned_rep(customer):
    territory = frappe.db.get_value("Customer", customer, "territory")
    person = frappe.db.get_value("Territory", territory, "custom_sales_person") if territory else None
    if not person:
        rows = frappe.get_all("Sales Team", filters={"parent":customer,"parenttype":"Customer"},pluck="sales_person")
        person = rows[0] if len(rows)==1 else None
    if not person or not frappe.db.exists("Sales Person",{"name":person,"enabled":1,"is_group":0}):
        frappe.throw("العميل يحتاج ربط بمندوب بيع فردي")
    return person


# The one visit that may be recorded before the customer is: only the name is written.
NEW_CUSTOMER_VISIT = "استهداف عميل جديد"


def visit_to_new_customer(doc):
    return doc.get("visit_type") == NEW_CUSTOMER_VISIT and not doc.get("customer")


def check_new_customer(doc):
    for field, message in (("customer_name", "اكتب اسم العميل الجديد"), ("notes", "اكتب ما تم في الزيارة")):
        if not isinstance(doc.get(field), str) or not doc.get(field).strip():
            frappe.throw(message)


def line_for_new_customer(person, user):
    """A rep's own line. With more than one, the one they last recorded a visit on; a region manager's is the region given to them."""
    lines = frappe.get_all("Territory", filters={"custom_sales_person": person, "is_group": 0}, pluck="name", order_by="lft")
    if len(lines) > 1:
        last = frappe.get_all("Customer Visit", filters={"owner": user, "territory": ["in", lines], "docstatus": ["<", 2]},
                              pluck="territory", order_by="visit_datetime desc", limit_page_length=1)
        return last[0] if last else lines[0]
    if lines:
        return lines[0]
    region = frappe.get_all("User Permission", filters={"user": user, "allow": "Territory"}, pluck="for_value",
                            order_by="is_default desc, creation", limit_page_length=1)
    return region[0] if region else None


def visit_type_options():
    """Visit types as configured on Customer Visit.visit_type in ERPNext."""
    field = frappe.get_meta("Customer Visit").get_field("visit_type")
    return [o.strip() for o in (field.options or "").split("\n") if o.strip()] if field else []


# A visit may be for more than one thing: "تجارب، تحصيل".
AND = "، "


def split_visit_types(value):
    return [part for part in (p.strip() for p in str(value or "").split(AND.strip())) if part]


def checked_visit_type(value):
    """The types of a visit in the order ERPNext lists them. Somebody new was only visited to win him."""
    options, chosen = visit_type_options(), split_visit_types(value)
    if not chosen or set(chosen) - set(options):
        frappe.throw("نوع الزيارة غير صحيح")
    if NEW_CUSTOMER_VISIT in chosen and len(set(chosen)) > 1:
        frappe.throw(f"لا يُختار مع «{NEW_CUSTOMER_VISIT}» نوع آخر")
    joined = AND.join(o for o in options if o in chosen)
    if len(joined) > 140:
        frappe.throw("اختر أنواعًا أقل للزيارة")
    return joined


@frappe.whitelist()
def visit_types():
    return visit_type_options()


@frappe.whitelist(methods=["POST"])
def create(doctype, payload, key):
    if doctype not in CREATES or not re.fullmatch("[a-f0-9]{48}", str(key)):
        frappe.throw("طلب غير صحيح")
    data = frappe.parse_json(payload)
    if not isinstance(data,dict):
        frappe.throw("بيانات غير صحيحة")
    existing = frappe.db.get_value(doctype, {"custom_field_request_key":key}, ["name","owner","docstatus"],as_dict=True)
    from red_app import visit_day
    if not existing and doctype=="Customer Visit":
        existing = visit_day.with_key(key)
    user = frappe.session.user
    if existing:
        if existing.owner!=user or existing.docstatus==2:
            frappe.throw("الطلب يحتاج مراجعة",frappe.PermissionError)
        return {"name":existing.name,"docstatus":existing.docstatus}
    manager = bool(MANAGERS.intersection(frappe.get_roles(user))) and field_user(user)
    if doctype=="Customer Visit" and visit_to_new_customer(data):
        check_new_customer(data)
    elif doctype in ("Sales Order","Sales Invoice","Customer Visit"):
        _check_customer(data.get("customer"))
    if doctype in ("Sales Order","Sales Invoice") and field_user(user):
        person=assigned_rep(data["customer"])
        data["sales_team"]=[dict(sales_person=person,allocated_percentage=100)]
    if doctype=="Customer Visit":
        data["visit_type"] = checked_visit_type(data.get("visit_type"))
        data["territory"]=frappe.db.get_value("Customer",data["customer"],"territory") if data.get("customer") else None
        if field_user(user):
            own=frappe.get_all("Sales Person",filters={"custom_user":user,"enabled":1},pluck="name")
            if len(own)!=1:
                frappe.throw("راجع ربط حسابك بمندوب واحد")
            data["sales_person"]=own[0]
    if doctype=="Customer" and manager:
        data.pop("sales_team",None)
    # Accept the same business fields as resource insert. Never pass internal flags.
    meta=frappe.get_meta(doctype)
    values={k:v for k,v in data.items() if meta.has_field(k) and k not in ("workflow_state","docstatus","owner","name","flags")}
    doc=frappe.new_doc(doctype)
    doc.update(values)
    doc.custom_field_request_key=key
    visit=visit_day.join(doc) if doctype=="Customer Visit" else None
    if visit:
        return {"name":visit.name,"docstatus":visit.docstatus,"joined":1}
    doc.insert()
    if manager and doctype=="Sales Order":
        from frappe.model.workflow import apply_workflow, get_transitions
        if doc.workflow_state!="في انتظار الحسابات":
            steps=[t for t in get_transitions(doc) if t.get("next_state")=="في انتظار الحسابات"]
            if len(steps)!=1:
                frappe.throw("لم يتوفر انتقال واحد معتمد للحسابات")
            doc=apply_workflow(doc.as_dict(),steps[0].get("action"))
    return {"name":doc.name,"docstatus":doc.docstatus,"workflow_state":doc.get("workflow_state")}


def validate_transfer(sales_person):
    user=frappe.session.user
    if not isinstance(sales_person,str) or not frappe.db.exists("Sales Person",{"custom_user":user,"enabled":1,"name":sales_person}):
        frappe.throw("الشحنة خارج نطاقك",frappe.PermissionError)


@frappe.whitelist()
def last_visits():
    from red_app.mobile_visits import _allowed_sales_people
    allowed=_allowed_sales_people(frappe.session.user)
    if not allowed:
        return []
    customers=_allowed_customers()
    rows=frappe.db.sql("""select customer,max(visit_datetime) as visit_datetime from `tabCustomer Visit`
        where sales_person in %s and docstatus<2 and coalesce(customer,'')!='' group by customer""",(tuple(allowed),),as_dict=True)
    return [r for r in rows if customers is None or r.customer in customers]


def customer_query(user=None):
    if frappe.local.site!=SITE:
        return None
    allowed=_allowed_customers(user)
    if allowed is None:
        return None
    if not allowed:
        return "1=0"
    return "`tabCustomer`.`name` in ("+",".join(frappe.db.escape(n) for n in sorted(allowed))+")"


def customer_permission(doc,user=None,ptype=None,**kwargs):
    if frappe.local.site!=SITE or not doc or getattr(doc,"is_new",lambda:False)():
        return True
    allowed=_allowed_customers(user)
    return allowed is None or (doc if isinstance(doc,str) else doc.name) in allowed


def before_visit(doc, method=None):
    if frappe.local.site!=SITE or not field_user(frappe.session.user):
        return
    new=visit_to_new_customer(doc)
    if not new:
        _check_customer(doc.customer)
    own=frappe.get_all("Sales Person",filters={"custom_user":frappe.session.user,"enabled":1},pluck="name")
    if len(own)!=1:
        frappe.throw("راجع ربط حسابك بمندوب واحد")
    doc.sales_person=own[0]
    doc.territory=line_for_new_customer(own[0],frappe.session.user) if new else frappe.db.get_value("Customer",doc.customer,"territory")
    if doc.get("reference_name"):
        kind=doc.get("reference_doctype")
        if kind not in ("Sales Invoice","Sales Order","Payment Entry"):
            frappe.throw("نوع مستند الزيارة غير صالح")
        ref=frappe.get_doc(kind,doc.reference_name)
        ref.check_permission("read")
        if (ref.party if kind=="Payment Entry" else ref.customer)!=doc.customer:
            frappe.throw("العميل غير مطابق للمستند")


@frappe.whitelist()
def references(customer):
    from erpnext.accounts.doctype.payment_entry.payment_entry import (
        _get_outstanding_reference_documents, filter_readable_vouchers)
    draft=collection_draft(customer)
    company=draft["company"]
    frappe.has_permission("Company","read",doc=company,throw=True)
    args=dict(party_type="Customer",party=customer,payment_type="Receive",company=company,
              party_account=draft["paid_from"])
    rows=_get_outstanding_reference_documents(args) or []
    visible=filter_readable_vouchers(rows) if rows else []
    allowed={(r["voucher_type"],r["voucher_no"]) for r in visible}
    # Opening entries are settlement summaries. A visible ledger line, active
    # assignment and the same receivable account are required for each reference.
    if rows and field_user(frappe.session.user):
        allowed.update(opening_links(customer,company,draft["paid_from"]))
    return [{k:r.get(k) for k in ("voucher_type","voucher_no","payment_term","due_date","outstanding_amount")}
            for r in rows if (r["voucher_type"],r["voucher_no"]) in allowed]



@frappe.whitelist()
def customer_advance(customer):
    """Total advance ERPNext would allocate to a new invoice of this customer.

    Uses the same Sales Invoice.get_advance_entries as allocate_advances_automatically,
    so the number the rep sees matches what the invoice will deduct. Returns only
    the total and a count, never the vouchers."""
    _check_customer(customer)
    from erpnext.accounts.party import get_party_account
    company = _company()
    account = get_party_account("Customer", customer, company)
    if not account:
        return {"amount": 0, "count": 0}
    invoice = frappe.new_doc("Sales Invoice")
    invoice.update({"company": company, "customer": customer, "debit_to": account})
    rows = invoice.get_advance_entries(include_unallocated=True) or []
    total = sum(flt(r.get("amount")) for r in rows)
    return {"amount": flt(total, 2), "count": len(rows)}

def opening_links(customer,company,account=None):
    filters={"party_type":"Customer","party":customer,"company":company,"is_cancelled":0}
    if account:
        filters["account"]=account
    entries=frappe.get_list("GL Entry",filters=filters,fields=["voucher_type","voucher_no"],limit_page_length=0)
    result=set()
    for kind in ("Sales Invoice","Journal Entry"):
        names=[e.voucher_no for e in entries if e.voucher_type==kind]
        if names:
            opening=frappe.get_all(kind,filters={"name":["in",names],"docstatus":1,"company":company,
                                                "is_opening":"Yes"},pluck="name")
            result.update((kind,n) for n in opening)
    return result


def receipt_document(draft):
    """Only used by collect. Document permissions and validations remain enabled."""
    from frappe.model.base_document import get_controller

    class MobileReceipt(get_controller("Payment Entry")):
        def update_outstanding_amounts(self):
            # ERPNext calls this after the GL/payment ledger is posted, only to
            # refresh the displayed outstanding. Validation already ran in
            # validate(); a settled opening entry is no longer listed then.
            self.flags.mobile_after_ledger = True
            try:
                return super().update_outstanding_amounts()
            finally:
                self.flags.mobile_after_ledger = False

        def set_missing_ref_details(self,force=False,update_ref_details_only_for=None,reference_exchange_details=None):
            if not field_user(frappe.session.user) or reference_exchange_details:
                return super().set_missing_ref_details(force,update_ref_details_only_for,reference_exchange_details)
            # Use the same server-calculated allocation as the customer's
            # ledger for migrated debt, without exposing the full voucher.
            from erpnext.accounts.doctype.payment_entry.payment_entry import _get_outstanding_reference_documents
            _check_customer(self.party)
            if self.company!=_company() or self.party_type!="Customer" or self.payment_type!="Receive":
                frappe.throw("نطاق السند غير صحيح",frappe.PermissionError)
            summary=opening_links(self.party,self.company,self.paid_from)
            ordinary=[]
            details=None
            for row in self.references:
                pair=(row.reference_doctype,row.reference_name)
                if not row.allocated_amount or (update_ref_details_only_for and pair not in update_ref_details_only_for):
                    continue
                if pair not in summary:
                    ordinary.append(pair)
                    continue
                if details is None:
                    rows=_get_outstanding_reference_documents(dict(payment_type="Receive",party_type="Customer",
                        company=self.company,party=self.party,party_account=self.paid_from)) or []
                    details={(r["voucher_type"],r["voucher_no"],r.get("payment_term") or ""):r for r in rows}
                detail=details.get((*pair,row.payment_term or ""))
                if self.flags.get("mobile_after_ledger"):
                    row.outstanding_amount=detail["outstanding_amount"] if detail else 0
                    continue
                if not detail or detail["account"]!=self.paid_from or detail["currency"]!=self.party_account_currency:
                    frappe.throw("راجع عملة ورصيد مستند التحصيل")
                if not 0<float(row.allocated_amount)<=float(detail["outstanding_amount"]):
                    frappe.throw("المبلغ يتجاوز المتبقي")
                row.total_amount=detail["invoice_amount"]
                row.outstanding_amount=detail["outstanding_amount"]
                row.exchange_rate=detail.get("exchange_rate") or 1
                row.due_date=detail.get("due_date")
            if ordinary:
                super().set_missing_ref_details(force,ordinary,reference_exchange_details)
    return MobileReceipt(draft)


def valid_expense_approver(approver, user, enabled, roles):
    return bool(approver and approver not in (user, "Guest", "Administrator")
                and enabled and "Expense Approver" in roles)


def set_expense_approver(claim):
    if frappe.local.site != SITE:
        return
    approver = frappe.db.get_value("Employee", claim.employee, "expense_approver")
    if not approver and not frappe.db.get_single_value(
            "HR Settings", "expense_approver_mandatory_in_expense_claim"):
        return
    enabled = approver and frappe.db.get_value("User", approver, "enabled")
    if not valid_expense_approver(approver, frappe.session.user, enabled,
                                  frappe.get_roles(approver) if enabled else []):
        frappe.throw("لم يتم تسجيل المصروف. راجع الإدارة لتحديد مسؤول اعتماد صالح في ملف الموظف.")
    claim.expense_approver = approver
