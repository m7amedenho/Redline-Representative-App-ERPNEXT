import frappe
from frappe.model.document import Document

from red_app import staff_orders


class StaffOrder(Document):
    def validate(self):
        staff_orders.validate(self)

    def on_update(self):
        staff_orders.saved(self)

    def apply_fieldlevel_read_permissions(self):
        """Somebody who only received the order sees their own row, not who else did or saw it."""
        super().apply_fieldlevel_read_permissions()
        user = frappe.session.user
        if user not in (self.owner, "Administrator") and not self.is_new() and not self.has_permission("write"):
            self.recipients = [row for row in self.recipients if row.user == user]
            self.seen_summary = None
