"""One set of pictures for a visit and the collection it is linked to.

A rep photographs the receipt once, on the visit or on the collection, before or after the two are linked. The other
document gets an attachment of its own that points to the same stored picture, so nothing is stored twice and deleting
an attachment, or a whole visit, never takes the picture away from the other document.

The work is done in the background after the save: the phone may send the picture and the visit at the same moment, and
whichever is saved last finds the other.
"""

import os

import frappe

from red_app.mobile_files import KINDS

VISIT = "Customer Visit"
STOP = "Customer Visit Stop"
PAYMENT = "Payment Entry"
PICTURES = KINDS | {".heic", ".heif"}


def _is_picture(file):
	return not file.is_folder and os.path.splitext(file.file_url or "")[1].lower() in PICTURES


def _visits_of(payment):
	"""The visits linked to the collection. One that names another customer's collection is left out."""
	party_type, party = frappe.db.get_value(PAYMENT, payment, ["party_type", "party"]) or (None, None)
	if party_type != "Customer" or not party:
		return []
	link = {"reference_doctype": PAYMENT, "reference_name": payment}
	names = set(frappe.get_all(VISIT, link, pluck="name"))
	if frappe.db.table_exists(STOP):  # a site that was not migrated yet
		names.update(frappe.get_all(STOP, link | {"parenttype": VISIT}, pluck="parent"))
	return frappe.get_all(VISIT, {"name": ["in", list(names)], "customer": party}, pluck="name") if names else []


def _payments_of(visit):
	"""The collections a visit is linked to, one for each time the customer was visited that day."""
	rows = [visit, *(visit.get("stops") or [])]
	return list(dict.fromkeys(row.reference_name for row in rows if row.reference_doctype == PAYMENT and row.reference_name))


def _attached_to(doctype, names):
	rows = frappe.get_all("File", {"attached_to_doctype": doctype, "attached_to_name": ["in", names]},
		["name", "file_url", "is_folder"], order_by="creation") if names else []
	return [row.name for row in rows if _is_picture(row)]


def _give(file, doctype, name):
	"""Attach the stored picture to the document too, in the name of whoever took it."""
	target = {"attached_to_doctype": doctype, "attached_to_name": name}
	same = [["file_url", "=", file.file_url]] + ([["content_hash", "=", file.content_hash]] if file.content_hash else [])
	if frappe.get_all("File", filters=target, or_filters=same, limit=1):
		return False
	user = frappe.session.user
	try:
		frappe.set_user(file.owner)
		file.create_attachment_copy(doctype, name, ignore_permissions=True)  # the link between the two was checked
	finally:
		frappe.set_user(user)
	return True


def share(payment, only=None):
	"""Complete the pictures of the collection and its visits. only: that one picture. Returns how many were added."""
	visits = _visits_of(payment)
	documents = [(PAYMENT, payment), *((VISIT, visit) for visit in visits)]
	# A visit with several collections does not say which of them its picture is of: it stays on the visit.
	alone = [visit for visit in visits if len(_payments_of(frappe.get_doc(VISIT, visit))) == 1]
	files = [only] if only else _attached_to(PAYMENT, [payment]) + _attached_to(VISIT, alone)
	added = 0
	for name in files if visits else []:
		if not frappe.db.exists("File", name):
			continue  # removed before its turn came
		file = frappe.get_doc("File", name)
		at = (file.attached_to_doctype, file.attached_to_name)
		if at in documents and (at[0] == PAYMENT or at[1] in alone):
			added += sum(_give(file, *document) for document in documents)
	return added


def run(payment, only=None):
	from frappe.utils.synchronization import filelock

	with filelock("visit_pictures", timeout=60):
		frappe.db.rollback()  # see what was saved while waiting
		share(payment, only)
		frappe.db.commit()


def _later(payment, only=None):
	frappe.enqueue("red_app.visit_pictures.run", queue="short", enqueue_after_commit=True, payment=payment, only=only)


def file_saved(doc, method=None):
	if doc.flags.copy_from_existing_file or doc.attached_to_doctype not in (VISIT, PAYMENT) or not doc.attached_to_name:
		return
	if not _is_picture(doc):
		return
	if doc.attached_to_doctype == PAYMENT:
		_later(doc.attached_to_name, doc.name)
		return
	if frappe.db.exists(VISIT, doc.attached_to_name):
		for payment in _payments_of(frappe.get_doc(VISIT, doc.attached_to_name)):
			_later(payment, doc.name)


def visit_saved(doc, method=None):
	before = doc.get_doc_before_save()
	known = _payments_of(before) if before and before.customer == doc.customer else []
	for payment in _payments_of(doc):
		if payment not in known:
			_later(payment)


def share_all():
	"""The documents linked before this was written."""
	payments = frappe.get_all(VISIT, {"reference_doctype": PAYMENT, "reference_name": ["is", "set"]}, pluck="reference_name", distinct=True)
	return {payment: added for payment in payments if (added := share(payment))}
