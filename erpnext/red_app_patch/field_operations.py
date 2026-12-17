"""Site-specific mobile operations. All queries use the current session."""
from datetime import date
from decimal import Decimal
import re

import frappe
from frappe.utils import cint
from werkzeug.exceptions import HTTPException
from werkzeug.wrappers import Response

SITE = "nahda.alexasfor.com"
MANAGERS = {"WF - Region Manager", "Region Manager"}
FIELD = MANAGERS | {"WF - Sales Rep", "Field Sales Rep"}


def field_user(user):
    if user in ("Guest", "Administrator"):
        return False
    roles = set(frappe.get_roles(user))
    return bool(roles & FIELD and not roles & {"System Manager", "WF - General Manager", "WF - Accounts Manager"})


def guard_desk():
    if frappe.local.site != SITE:
        return
    request = frappe.local.request
    first = request.path.strip("/").split("/")[0].lower()
    if first not in ("app", "desk") or not field_user(frappe.session.user):
        return
    html = """<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Red ERP</title><body style="font:18px sans-serif;text-align:center;margin:15vh auto">
    <h1>Red ERP</h1><p>حسابك مخصص لتطبيق الموبايل.</p>
    <a href="redapp://home">فتح التطبيق</a>
    <p>لو التطبيق غير مثبت، اطلب نسخة الشركة من المكتب.</p>
    <script>if (/Android/i.test(navigator.userAgent)) location.href='redapp://home';</script></body></html>"""
    raise HTTPException(response=Response(html, status=403, content_type="text/html; charset=utf-8",
                                         headers={"Cache-Control": "private, no-store"}))


def _company():
    user = frappe.session.user
    rows = frappe.get_all("Employee", filters={"status": "Active", "user_id": user}, pluck="company", limit_page_length=2)
    if len(rows) == 1:
        return rows[0]
    allowed = frappe.get_list("Company", pluck="name", limit_page_length=2)
    if len(allowed) == 1:
        return allowed[0]
    frappe.throw("تعذر تحديد الشركة. راجع ربط الموظف بالشركة.")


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
    if not data.get("references"):
        frappe.throw("حدد مستندات التحصيل")
    permitted={(r["voucher_type"],r["voucher_no"],r.get("payment_term") or "") for r in references(data["party"])}
    for ref in data["references"]:
        if (ref.get("reference_doctype"),ref.get("reference_name"),ref.get("payment_term") or "") not in permitted:
            frappe.throw("تغيرت المديونية أو الصلاحيات. حدّث كشف العميل.")
        if ref.get("reference_doctype") not in ("Journal Entry", "Sales Invoice", "Sales Order", "Payment Entry"):
            frappe.throw("نوع مستند غير مدعوم")
        doc.append("references", {k: ref.get(k) for k in ("reference_doctype","reference_name","allocated_amount","payment_term")})
    doc.insert()
    if abs(doc.unallocated_amount or 0)>0.001 or doc.difference_amount:
        frappe.throw("تأكد من توزيع المبلغ بالكامل")
    doc.submit()
    return {"name": doc.name}


@frappe.whitelist()
def ledger(start, end, customer=None, account=None, offset=0):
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
        "voucher_no","against","debit","credit","remarks"],order_by="posting_date asc, creation asc, name asc",
        limit_start=cint(offset),limit_page_length=51)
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


@frappe.whitelist(methods=["POST"])
def create(doctype, payload, key):
    if doctype not in CREATES or not re.fullmatch("[a-f0-9]{48}", str(key)):
        frappe.throw("طلب غير صحيح")
    data = frappe.parse_json(payload)
    if not isinstance(data,dict):
        frappe.throw("بيانات غير صحيحة")
    existing = frappe.db.get_value(doctype, {"custom_field_request_key":key}, ["name","owner","docstatus"],as_dict=True)
    user = frappe.session.user
    if existing:
        if existing.owner!=user or existing.docstatus==2:
            frappe.throw("الطلب يحتاج مراجعة",frappe.PermissionError)
        return {"name":existing.name,"docstatus":existing.docstatus}
    manager = bool(MANAGERS.intersection(frappe.get_roles(user))) and field_user(user)
    if doctype in ("Sales Order","Sales Invoice","Customer Visit"):
        _check_customer(data.get("customer"))
    if doctype in ("Sales Order","Sales Invoice") and field_user(user):
        person=assigned_rep(data["customer"])
        data["sales_team"]=[dict(sales_person=person,allocated_percentage=100)]
    if doctype=="Customer Visit":
        if data.get("visit_type") not in {"زيارة","بيع","تحصيل","متابعة","تنشيط"}:
            frappe.throw("نوع الزيارة غير صحيح")
        data["territory"]=frappe.db.get_value("Customer",data["customer"],"territory")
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
        where sales_person in %s and docstatus<2 group by customer""",(tuple(allowed),),as_dict=True)
    return [r for r in rows if customers is None or r.customer in customers]


def customer_query(user=None):
    from red_app.customer_visibility import customer_query as original
    condition=original(user)
    if condition or frappe.local.site!=SITE:
        return condition
    allowed=_allowed_customers(user)
    if allowed is None:
        return None
    if not allowed:
        return "1=0"
    return "`tabCustomer`.`name` in ("+",".join(frappe.db.escape(n) for n in sorted(allowed))+")"


def customer_permission(doc,user=None,ptype=None,**kwargs):
    from red_app.customer_visibility import customer_has_permission
    if not customer_has_permission(doc,user,ptype):
        return False
    if frappe.local.site!=SITE or not doc or getattr(doc,"is_new",lambda:False)():
        return True
    allowed=_allowed_customers(user)
    return allowed is None or (doc if isinstance(doc,str) else doc.name) in allowed


def before_visit(doc, method=None):
    if frappe.local.site!=SITE or not field_user(frappe.session.user):
        return
    _check_customer(doc.customer)
    own=frappe.get_all("Sales Person",filters={"custom_user":frappe.session.user,"enabled":1},pluck="name")
    if len(own)!=1:
        frappe.throw("راجع ربط حسابك بمندوب واحد")
    doc.sales_person=own[0]
    doc.territory=frappe.db.get_value("Customer",doc.customer,"territory")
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
