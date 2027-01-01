"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_invoice_settlement.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from datetime import datetime
from unittest import mock


class Row(dict):
    __getattr__ = dict.get


def throw(message, *_):
    raise ValueError(message)


frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
frappe.throw = throw
utils = types.ModuleType("frappe.utils")
utils.flt = lambda v, precision=None: round(float(v or 0), 2 if precision is None else precision)
utils.cint = lambda v: int(v or 0)
utils.get_datetime = lambda v: v
frappe.utils = utils
settle = types.ModuleType("red_app.auto_settle")
settle.ADVANCE = "custom_keep_as_advance"
spec = importlib.util.spec_from_file_location("st", pathlib.Path(__file__).with_name("invoice_settlement.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils, "red_app": types.ModuleType("red_app"), "red_app.auto_settle": settle}):
    spec.loader.exec_module(m)


class Invoice(Row):
    advances = None

    def append(self, field, row):
        self.advances.append(Row(row))

    def get_amount_to_allocate(self):
        return self["total"]

    def get_advance_entries(self):
        return [Row(reference_type="Payment Entry", reference_name=r["name"], amount=r["amount"], exchange_rate=1) for r in self["receipts"]]


def receipt(name, amount, hour, kept=None, advance=0):
    return Row(name=name, amount=amount, creation=datetime(2027, 1, 1, hour), custom_keep_as_advance=advance, custom_for_invoice=kept)


def invoice(total, *receipts, **more):
    doc = Invoice(name="INV", total=total, receipts=receipts, _action="submit", custom_field_request_key="k", customer="C",
                  creation=datetime(2027, 1, 1, 10), **more)
    doc.advances = []
    frappe.get_all = lambda *a, **k: list(receipts)
    m.take_receipts(doc)
    return [(a.reference_name, a.allocated_amount) for a in doc.advances]


class TakeTest(unittest.TestCase):
    def test_money_kept_for_it_comes_first(self):
        self.assertEqual(invoice(100, receipt("LATER", 80, 11), receipt("OWN", 60, 12, "INV", 1)), [("OWN", 60), ("LATER", 40)])

    def test_money_of_others_stays(self):
        self.assertEqual(invoice(100, receipt("BEFORE", 80, 9), receipt("ADVANCE", 80, 11, advance=1), receipt("OTHER", 80, 11, "X", 1)), [])

    def test_only_an_approved_sale_of_the_app(self):
        paid = receipt("P", 10, 11)
        self.assertEqual(invoice(100, paid), [("P", 10)])
        for more in ({"is_return": 1}, {"is_pos": 1}, {"allocate_advances_automatically": 1}):
            self.assertEqual(invoice(100, paid, **more), [], more)


class Receipt(Row):
    def set(self, field, value):
        self[field] = value


class KeepTest(unittest.TestCase):
    def keep(self, found, due=()):
        frappe.db = types.SimpleNamespace(get_value=lambda *a, **k: found)
        paid = Receipt(party="C", company="R", paid_amount=100)
        return m.keep_for(paid, "INV", due), paid

    def test_waiting(self):
        rows, paid = self.keep(Row(customer="C", company="R"))
        self.assertEqual((rows, paid.custom_for_invoice, paid.custom_keep_as_advance), ([], "INV", 1))

    def test_approved_meanwhile(self):
        rows, _ = self.keep(Row(customer="C", company="R"), [{"voucher_type": "Sales Invoice", "voucher_no": "INV", "outstanding_amount": 60},
                                                             {"voucher_type": "Sales Invoice", "voucher_no": "OLD", "outstanding_amount": 60}])
        self.assertEqual([(r["reference_name"], r["allocated_amount"]) for r in rows], [("INV", 60)])

    def test_gone_keeps_the_money_and_a_strangers_is_refused(self):
        rows, paid = self.keep(None)
        self.assertEqual((rows, paid.custom_for_invoice, paid.custom_keep_as_advance), ([], None, 1))
        self.assertRaises(ValueError, self.keep, Row(customer="D", company="R"))


if __name__ == "__main__":
    unittest.main()
