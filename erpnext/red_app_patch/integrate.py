"""Build source replacements from a pinned red_app backup without editing ERPNext."""
def integrate(source):
    changes={}
    s=source['hooks.py']
    for a,b in [('on_stock_submitted','stock_submitted'),('on_workflow_action_created','action_created'),('on_workflow_action_updated','action_updated'),('on_document_updated','updated')]:
        s=s.replace('red_app.mobile_notifications.'+a,'red_app.field_delivery.'+b)
    s+="""
before_request = ["red_app.field_operations.guard_desk"]
doc_events.setdefault("Customer Visit", {})["before_insert"] = "red_app.field_operations.before_visit"
permission_query_conditions["Customer"] = "red_app.field_operations.customer_query"
has_permission["Customer"] = "red_app.field_operations.customer_permission"
"""
    changes['hooks.py']=s
    s=source['customer_visit.py'].replace('allowed = {"بيع"', 'allowed = {"زيارة", "بيع"')
    changes['customer_visit.py']=s
    s=source["mobile_expenses.py"].replace('"Field Sales Rep", "WF - Region Manager"', '"Field Sales Rep", "Region Manager", "WF - Region Manager"')
    s=s.replace('    company = frappe.get_cached_doc("Company", employee.company)', '''    if frappe.db.get_value("Sales Person", sales_person, "is_group"):
        if not roles.intersection({"Region Manager","WF - Region Manager","WF - General Manager","System Manager"}):
            frappe.throw("سجل المندوب تجميعي. راجع الإدارة")
        sales_person = None
    company = frappe.get_cached_doc("Company", employee.company)''')
    anchor = "        claim.insert("
    if s.count(anchor) != 1:
        raise ValueError("Unexpected mobile_expenses insertion point")
    s=s.replace(anchor, """        from red_app.field_operations import set_expense_approver
        set_expense_approver(claim)
""" + anchor)
    changes['mobile_expenses.py']=s
    s=source['api.py']
    for func in ('get_pending_transfers','get_completed_transfers'):
        tag=f'def {func}(sales_person):'
        s=s.replace(tag,tag+'''
    from red_app.field_operations import validate_transfer, SITE
    if frappe.local.site==SITE:
        validate_transfer(sales_person)''')
    s=s.replace('        limit_page_length=50,\n        ignore_permissions=True,','        limit_page_length=0,\n        ignore_permissions=True,')
    s=s.replace('def notify_receipt_roles(doc, source_name):','''def notify_receipt_roles(doc, source_name):
    from red_app.field_operations import SITE
    if frappe.local.site==SITE:
        source=frappe.get_doc("Stock Entry",source_name)
        from red_app.field_delivery import close_receipt
        close_receipt(source)
        if source.owner and source.owner!=frappe.session.user and frappe.has_permission("Stock Entry","read",source,user=source.owner):
            from red_app.field_delivery import receipt_notice
            receipt_notice(source)
        return''')
    changes['api.py']=s
    s=source['mobile_team.py']
    i=s.index('        # Attribution is explicit')
    j=s.index('        collections = debt',i)
    s=s[:i]+'''        # Attribute a customer once. Current territory wins after a transfer.
        customers = frappe.db.sql("""select c.name from tabCustomer c
            join tabTerritory t on t.name=c.territory
            where t.custom_sales_person=%(rep)s or
            (coalesce(t.custom_sales_person,'')='' and
              (select count(*) from `tabSales Team` s where s.parent=c.name and s.parenttype='Customer')=1
              and exists (select 1 from `tabSales Team` st where st.parent=c.name and st.parenttype='Customer'
                             and st.sales_person=%(rep)s))""",params,pluck=True)
'''+s[j:]
    changes['mobile_team.py']=s
    s=source['fcm.py'].replace('channel_id="redline_updates_v2",','''channel_id=("redline_action" if title.startswith(("عليك الدور","مطلوب تعديل منك"))
                                    else "redline_info" if " • " in title else "redline_updates_v2"),''')
    changes['fcm.py']=s
    return changes

