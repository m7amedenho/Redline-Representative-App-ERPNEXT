"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_expenses.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock


class Refused(Exception):
    pass


def throw(message, *_):
    raise Refused(message)


frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
frappe.throw = throw
utils = types.ModuleType("frappe.utils")
utils.flt = lambda v, precision=None: round(float(v or 0), precision) if precision is not None else float(v or 0)
utils.getdate = lambda *a: "2027-01-01"
spec = importlib.util.spec_from_file_location("me", pathlib.Path(__file__).with_name("mobile_expenses.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)

BOX = types.SimpleNamespace(name="T", treasury_name="نقدي", account="A")


class OverdraftTest(unittest.TestCase):
    def spend(self, held, amount):
        frappe.db = types.SimpleNamespace(sql=lambda *a: [[held]])
        m.refuse_overdraft(BOX, amount)

    def test_what_is_there_can_be_spent(self):
        self.spend(100, 100)
        self.spend(100.004, 100)
        self.spend(0.1 + 0.2, 0.3)

    def test_more_is_refused_with_the_words_the_app_knows(self):
        for held, amount in ((None, 1), (0, 0.01), (99.99, 100), (-5, 1)):
            with self.assertRaisesRegex(Refused, "الرصيد لا يسمح"):
                self.spend(held, amount)


if __name__ == "__main__":
    unittest.main()
