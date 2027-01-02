import frappe
from frappe.model.document import Document


class RedlineAccessSettings(Document):
	def validate(self):
		self.refuse_repeated("storekeepers", "company")
		self.refuse_repeated("customer_access", "user")
		self.refuse_repeated("value_viewers", "user")
		for row in self.storekeepers:
			store = frappe.db.get_value("Warehouse", row.warehouse, ["company", "is_group"], as_dict=True)
			if not store or store.company != row.company or store.is_group:
				frappe.throw(f"الصف {row.idx}: يجب أن يكون المخزن الرئيسي مخزنًا فعليًا تابعًا للشركة نفسها.")

	def refuse_repeated(self, table, field):
		seen = set()
		for row in self.get(table):
			if row.get(field) in seen:
				frappe.throw(f"الصف {row.idx}: «{row.get(field)}» مكرر في جدول «{self.meta.get_label(table)}».")
			seen.add(row.get(field))

	def on_update(self):
		from red_app.access_settings import forget

		forget()
