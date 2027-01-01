"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_invoice_receipt.py"""
import importlib.util
import json
import pathlib
import sys
import types
import unittest
from unittest import mock


class Refused(Exception):
    pass


def throw(message, *_):
    raise Refused(message)


class Row(dict):
    __getattr__ = dict.get


frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
frappe.throw, frappe.PermissionError, frappe.as_json = throw, PermissionError, json.dumps
frappe.parse_json = lambda v: json.loads(v) if isinstance(v, str) else v
frappe.session = types.SimpleNamespace(user="rep@x.com")
utils = types.ModuleType("frappe.utils")
utils.flt = lambda v, precision=None: round(float(v or 0), precision) if precision is not None else float(v or 0)
utils.cint = lambda v: int(v or 0)
utils.nowdate = lambda: "2027-01-01"
red_app, operations = types.ModuleType("red_app"), types.ModuleType("red_app.field_operations")
operations.create, operations.field_user = None, lambda user: True
spec = importlib.util.spec_from_file_location("ir", pathlib.Path(__file__).with_name("invoice_receipt.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils, "red_app": red_app, "red_app.field_operations": operations}):
    spec.loader.exec_module(m)

KEY = "a" * 48


class Box(Row):
    def check_permission(self, kind):
        pass


class SaveTest(unittest.TestCase):
    def run_save(self, total=500, known=False, data=None, mine=True, account="1110", **money):
        self.sent, self.saved = [], []
        invoice = types.SimpleNamespace(rounded_total=0, grand_total=total, payments=[types.SimpleNamespace(amount=None)], save=lambda: self.saved.append(1))
        self.invoice = invoice
        box = Box(company="بذور", linked_employees=[Row(employee="E-1" if mine else "E-2")])
        values = {"Treasury": "T-1", "Employee": "E-1", "Mode of Payment Account": account}
        frappe.db = types.SimpleNamespace(exists=lambda *a: known, get_value=lambda dt, *a: values[dt])
        frappe.get_doc = lambda dt, name: box if dt == "Treasury" else invoice
        m.create = lambda dt, payload, key: self.sent.append(json.loads(payload)) or {"name": "INV-1", "docstatus": 0}
        m.due_date = lambda data, company: "2027-02-01"
        receipt = {"amount": 300, "full": 0, "paid_to": "1110", "mode_of_payment": "M", **money}
        return m.save(json.dumps(data or {"customer": "C", "payment_terms_template": "30"}), KEY, json.dumps(receipt))

    def test_the_payment_is_part_of_the_invoice(self):
        self.assertEqual(self.run_save()["name"], "INV-1")
        sent = self.sent[0]
        self.assertEqual((sent["is_pos"], sent["payments"], sent["company"]), (1, [{"mode_of_payment": "M", "amount": 300}], "بذور"))
        self.assertEqual(sent["due_date"], "2027-02-01")
        self.assertNotIn("payment_terms_template", sent)
        self.assertEqual(self.saved, [])

    def test_all_of_it_follows_the_rounding_of_the_server(self):
        self.run_save(total=300.4, full=1)
        self.assertEqual((self.invoice.payments[0].amount, self.saved), (300.4, [1]))
        self.run_save(total=299.6, full=1)
        self.assertEqual(self.invoice.payments[0].amount, 299.6)

    def test_more_than_the_invoice_is_refused_with_its_total(self):
        for full in (0, 1):
            with self.assertRaisesRegex(Refused, "250.00"):
                self.run_save(total=250, full=full)

    def test_no_money_no_payment(self):
        for bad in (0, -1, None, "", float("inf")):
            with self.assertRaises(Refused):
                self.run_save(amount=bad)
            self.assertEqual(self.sent, [])

    def test_only_the_reps_own_treasury_and_its_own_account(self):
        with self.assertRaisesRegex(Refused, "غير مخصصة"):
            self.run_save(mine=False)
        with self.assertRaisesRegex(Refused, "لا يطابق"):
            self.run_save(account="other")
        with self.assertRaisesRegex(Refused, "شركة"):
            self.run_save(data={"customer": "C", "company": "مبيدات"})
        self.assertEqual(self.sent, [])

    def test_sent_again_it_changes_nothing(self):
        self.run_save(known=True)
        self.assertNotIn("is_pos", self.sent[0])
        self.assertEqual(self.saved, [])

    def test_a_return_takes_no_money(self):
        with self.assertRaisesRegex(Refused, "مرتجع"):
            self.run_save(data={"customer": "C", "is_return": 1})


if __name__ == "__main__":
    unittest.main()
