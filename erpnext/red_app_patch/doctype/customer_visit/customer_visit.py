# Copyright (c) 2026, Red Technology and contributors
# For license information, please see license.txt

import frappe
from frappe import _
from frappe.model.document import Document


class CustomerVisit(Document):
	def validate(self):
		from red_app.field_operations import check_new_customer, checked_visit_type, visit_to_new_customer

		unchanged = not self.is_new() and not self.has_value_changed("visit_type")
		if not unchanged:
			self.visit_type = checked_visit_type(self.visit_type)
		if visit_to_new_customer(self):
			check_new_customer(self)
			self.customer_name = self.customer_name.strip()
		elif not self.customer:
			frappe.throw(_("اختر العميل"))
		if self.reference_name and not self.reference_doctype:
			frappe.throw(_("حدد نوع المستند المرتبط"))
		if self.reference_doctype and self.reference_name:
			if not frappe.db.exists(self.reference_doctype, self.reference_name):
				frappe.throw(_("المستند المرتبط غير موجود"))
