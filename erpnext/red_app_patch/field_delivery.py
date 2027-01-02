"""One notification per business event and recipient on the field site."""
import hashlib
from html import escape

import frappe
from red_app import mobile_notifications as legacy
from red_app.field_operations import SITE

STAGES = {
    "في انتظار مدير المنطقة": {"WF - Region Manager","Region Manager"},
    "في انتظار الحسابات": {"WF - Accounts Manager"},
    "في انتظار المدير العام": {"WF - General Manager"},
    "في انتظار أمين المخزن": {"Stock User","Stock Manager"},
}
CORRECTION="مطلوب تعديل"
MAIL_ROLES=("WF - Accounts Manager","WF - General Manager")


def digest(*parts):
    return hashlib.sha256(repr(parts).encode()).hexdigest()


def channels(owner, stage, prior, actors, changed):
    targets={u:"update" for u in (set(prior)|{owner}) if u} if changed or stage in ("مرفوض",CORRECTION) else {}
    if stage not in STAGES and stage not in (CORRECTION,"مسودة"):
        # It has ended: everyone who took part hears of it.
        targets={u:"update" for u in set(prior)|{owner} if u}
    if stage==CORRECTION:
        targets[owner]="revision"
    elif stage in STAGES:
        for u in actors:
            targets[u]="action"
    return targets


def _mail_users():
    """Those who hear by e-mail too: accounts, the general manager and the storekeepers."""
    from red_app.access_settings import storekeepers
    users=set(frappe.get_all("Has Role",filters={"parenttype":"User","role":["in",MAIL_ROLES]},pluck="parent"))
    users|={row["user"] for row in storekeepers()}
    return {u for u in users if u not in ("Administrator","Guest") and frappe.db.get_value("User",u,"enabled")}


def _naming(doc, label):
    """The document as people know it: a customer by name, anything else by its number and customer."""
    if doc.doctype=="Customer":
        return f"{label} {doc.customer_name or doc.name}"
    customer=doc.get("customer_name")
    return f"{label} {doc.name}"+(f" - {customer}" if customer else "")


def _actors(doc, stage, owner=None):
    if stage not in STAGES:
        return set()
    if stage=="في انتظار أمين المخزن":
        from red_app.access_settings import storekeeper
        keeper=storekeeper(doc.get("company"))
        users={keeper["user"]} if keeper else set()
    elif stage=="في انتظار مدير المنطقة":
        users=set(legacy.manager_users(owner or doc.owner))
    else:
        from frappe.model.workflow import get_workflow_name
        from frappe.workflow.doctype.workflow_action.workflow_action import get_next_possible_transitions,get_users_next_action_data
        wf=get_workflow_name(doc.doctype)
        transitions=get_next_possible_transitions(wf,stage,doc) if wf else []
        users=set(get_users_next_action_data([t for t in transitions if t.allowed in STAGES[stage]],doc))
    # Somebody who has left keeps the roles and the place in the team, but it is nobody's turn.
    return {u for u in users if frappe.db.get_value("User",u,"enabled") and STAGES[stage].intersection(frappe.get_roles(u)) and
            legacy._user_in_company(u,doc.get("company")) and frappe.has_permission(doc.doctype,"read",doc,user=u)}


def _goods_message(doc, title):
    """What the storekeeper has to prepare, complete in the mail itself."""
    rep=doc.get("المندوب") or frappe.db.get_value("Sales Person",{"custom_user":doc.owner},"name") or frappe.utils.get_fullname(doc.owner)
    customer=doc.get("customer_name") or (doc.get("customer") and frappe.db.get_value("Customer",doc.customer,"customer_name"))
    date=doc.get("delivery_date") or doc.get("schedule_date")
    facts=[("المندوب",rep),("العميل",customer),("تاريخ التسليم",date and frappe.utils.formatdate(date,"dd-MM-yyyy")),("الشركة",doc.company)]
    cell='style="border:1px solid #d5dae1;padding:8px"'
    rows="".join(f"<tr><td {cell}>{escape(str(row.item_name or row.item_code))}</td>"
        f"<td {cell} align=\"center\">{frappe.utils.flt(row.qty):g} {escape(str(row.uom or ''))}</td>"
        f"<td {cell}>{escape(str(row.get('warehouse') or ''))}</td></tr>" for row in doc.items)
    url=escape(frappe.utils.get_url_to_form(doc.doctype,doc.name),quote=True)
    return (f'<div dir="rtl" style="font-family:Tahoma,Arial,sans-serif;font-size:14px"><h3>{escape(title)}</h3>'
        +"".join(f"<p style=\"margin:4px 0\">{name}: <b>{escape(str(value))}</b></p>" for name,value in facts if value)
        +f'<table style="border-collapse:collapse;margin:14px 0"><tr style="background:#eef1f5"><th {cell}>الصنف</th><th {cell}>الكمية</th>'
        f'<th {cell}>المخزن</th></tr>{rows}</table><p><a href="{url}">فتح المستند في النظام</a></p></div>')


def _mail_approved_order(doc):
    """An approved order whose goods are all in the main store makes no goods request, so it is mailed by itself."""
    if doc.doctype!="Sales Order" or doc.workflow_state!="معتمد نهائيا":
        return
    from red_app.access_settings import storekeeper
    keeper=storekeeper(doc.company)
    if not keeper or any(row.warehouse!=keeper["warehouse"] for row in doc.items):
        return
    for user in {keeper["user"]} & _mail_users():
        # Once for each order, whatever is changed in it later.
        if frappe.db.exists("Email Queue",{"reference_doctype":doc.doctype,"reference_name":doc.name,"message_id":["like","storekeeper-%"]}):
            continue
        address=frappe.db.get_value("User",user,"email")
        if address:
            subject=f"طلبية معتمدة للصرف • {doc.name}"
            frappe.sendmail(recipients=[address],subject=subject,message=_goods_message(doc,subject),reference_doctype=doc.doctype,
                            reference_name=doc.name,message_id=f"storekeeper-{digest(doc.name)[:24]}@{frappe.local.site}",now=False)


def updated(doc,method=None):
    if frappe.local.site!=SITE:
        return legacy.on_document_updated(doc,method)
    stage=doc.get("workflow_state")
    if not stage:
        return
    old=doc.get_doc_before_save()
    changed=bool(old and old.get("workflow_state")==stage)
    if changed:
        from frappe.core.doctype.version.version import get_diff
        diff=get_diff(old,doc)
        if not diff or not any(diff.get(k) for k in ("changed","added","removed","row_changed")):
            return
    event=digest(doc.doctype,doc.name,str(doc.modified),stage)
    frappe.enqueue("red_app.field_delivery.dispatch",queue="short",enqueue_after_commit=True,
        doctype=doc.doctype,name=doc.name,version=str(doc.modified),event_key=event,changed=changed,
        job_id="field-"+event,deduplicate=True)


def action_created(doc,method=None):
    if frappe.local.site!=SITE or doc.reference_doctype not in legacy.DOCTYPE_LABELS:
        return legacy.on_workflow_action_created(doc,method)


def action_updated(doc,method=None):
    if frappe.local.site!=SITE or doc.reference_doctype not in legacy.DOCTYPE_LABELS:
        return legacy.on_workflow_action_updated(doc,method)


def dispatch(doctype,name,version,event_key=None,changed=False,event=None):
    # frappe.enqueue owns an `event` kwarg, so the key travels as event_key.
    event=event_key or event
    if not event:
        return
    if frappe.local.site!=SITE or not frappe.db.exists(doctype,name):
        return
    doc=frappe.get_doc(doctype,name,for_update=True)
    if str(doc.modified)!=version:
        return
    stage=doc.workflow_state
    filters={"document_type":doctype,"document_name":name,"custom_delivery_key":["is","set"]}
    prior=frappe.get_all("Notification Log",filters=filters,pluck="for_user")
    from red_app.document_path import moves_of,writer
    owner=writer(doc.owner,moves_of(doctype,name))
    actors=_actors(doc,stage,owner)
    previous=frappe.get_all("Notification Log",filters=dict(filters,custom_field_pending=1),fields=["name","for_user","custom_delivery_key"])
    targets=channels(owner,stage,prior,actors,changed)
    for row in previous:
        if row.custom_delivery_key!=digest(event,row.for_user):
            frappe.db.set_value("Notification Log",row.name,"custom_field_pending",0,update_modified=False)
    mail=_mail_users()
    for user,kind in targets.items():
        if not user or user in ("Guest","Administrator") or not frappe.db.get_value("User",user,"enabled"):
            continue
        if not frappe.has_permission(doctype,"read",doc,user=user):
            continue
        if kind=="update" and user==doc.modified_by:
            continue  # Their own doing.
        key=digest(event,user)
        if frappe.db.exists("Notification Log",{"custom_delivery_key":key}):
            continue
        tag={"revision":"مطلوب تعديل منك","action":"عليك الدور","update":"تم التعديل" if changed else stage}[kind]
        subject=f"{tag} • {_naming(doc,legacy.DOCTYPE_LABELS.get(doctype,doctype))}"
        message=f'<div dir="rtl">{escape(stage)} | بواسطة: {escape(frappe.utils.get_fullname(doc.modified_by))}</div>'
        frappe.get_doc(dict(doctype="Notification Log",type="Alert",for_user=user,subject=subject,
            email_content=message,document_type=doctype,document_name=name,custom_delivery_key=key,
            custom_field_pending=int(kind!="update"))).insert(ignore_permissions=True)
        if kind!="update" and user in mail and not (changed and user in {r.for_user for r in previous}):
            address=frappe.db.get_value("User",user,"email")
            if address:
                if stage=="في انتظار أمين المخزن":
                    message=_goods_message(doc,subject)
                frappe.sendmail(recipients=[address],subject=subject,message=message,
                                reference_doctype=doctype,reference_name=name,now=False)
    if not changed:
        _mail_approved_order(doc)


@frappe.whitelist()
def inbox():
    user=frappe.session.user
    fields=["name","subject","type","read","creation","document_type","document_name","custom_field_pending","custom_delivery_key"]
    filters={"for_user":user,"document_type":["!=","Email Queue"]}
    pending=frappe.get_list("Notification Log",filters=dict(filters,custom_field_pending=1),fields=fields,order_by="creation desc",limit_page_length=0)
    recent=frappe.get_list("Notification Log",filters=filters,fields=fields,order_by="creation desc",limit_page_length=250)
    result={}
    for row in pending+recent:
        if row.document_type in legacy.DOCTYPE_LABELS and not row.custom_delivery_key:
            continue
        row.pop("custom_delivery_key",None)
        result[row.name]=row
    return list(result.values())


def receipt_notice(source):
    key=digest("received",source.name,source.owner)
    if not frappe.db.exists("Notification Log",{"custom_delivery_key":key}):
        frappe.get_doc(dict(doctype="Notification Log",type="Alert",for_user=source.owner,
            subject=f"تم الاستلام • {source.name}",document_type="Stock Entry",document_name=source.name,
            custom_delivery_key=key)).insert(ignore_permissions=True)



def stock_submitted(doc, method=None):
    if frappe.local.site != SITE:
        return legacy.on_stock_submitted(doc, method)
    if (not frappe.conf.get("redline_delivery_v2") or doc.purpose != "Material Transfer"
            or doc.get("outgoing_stock_entry") or doc.get("custom_is_received")
            or not doc.get("custom_sales_rep")):
        return
    user = frappe.db.get_value("Sales Person", doc.custom_sales_rep, "custom_user")
    if not user or not frappe.db.get_value("User",user,"enabled"):
        return
    key = digest("incoming",doc.name,user)
    if frappe.db.exists("Notification Log",{"custom_delivery_key":key}):
        return
    subject = f"عليك الدور • استلام بضاعة {doc.name}"
    frappe.get_doc(dict(doctype="Notification Log",type="Alert",for_user=user,
        subject=subject,document_type="Stock Entry",document_name=doc.name,
        custom_delivery_key=key,custom_field_pending=1)).insert(ignore_permissions=True)
    if user in _mail_users():
        address = frappe.db.get_value("User",user,"email")
        if address:
            frappe.sendmail(recipients=[address],subject=subject,message=escape(subject),
                            reference_doctype="Stock Entry",reference_name=doc.name,now=False)


def close_receipt(source):
    filters = dict(document_type="Stock Entry",document_name=source.name,custom_field_pending=1)
    for name in frappe.get_all("Notification Log", filters=filters, pluck="name"):
        frappe.db.set_value("Notification Log",name,"custom_field_pending",0,update_modified=False)
