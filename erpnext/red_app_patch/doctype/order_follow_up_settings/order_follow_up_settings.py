import frappe
from frappe.model.document import Document


class OrderFollowUpSettings(Document):
	def validate(self):
		for fieldname in ("days_after_delivery", "repeat_every_days", "manager_wait_hours"):
			if (self.get(fieldname) or 0) < 0:
				frappe.throw(f"لا يمكن أن يكون «{self.meta.get_label(fieldname)}» أقل من صفر.")
		if not 0 <= (self.send_hour or 0) <= 23:
			frappe.throw("وقت الإرسال يجب أن يكون من 0 إلى 23.")
		for row in self.unavailable_managers:
			if row.to_date and str(row.to_date) < str(row.from_date):
				frappe.throw(f"الصف {row.idx}: تاريخ النهاية قبل تاريخ البداية.")
