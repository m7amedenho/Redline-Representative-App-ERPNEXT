"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_ledger.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.cint = utils.flt = None
spec = importlib.util.spec_from_file_location("ml", pathlib.Path(__file__).with_name("mobile_ledger.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)


class LedgerTest(unittest.TestCase):
    def test_kind(self):
        for args, text in (
            (("Payment Entry", "Receive", "Customer", True), "تحصيل"),
            (("Payment Entry", "Pay", "Customer", False), "رد مبلغ لعميل"),
            (("Payment Entry", "Pay", "Employee", False), "صرف"),
            (("Payment Entry", "Internal Transfer", None, True), "تحويل وارد"),
            (("Payment Entry", "Internal Transfer", None, False), "تحويل صادر"),
            (("Expense Claim", None, "Employee", False), "مصروف"),
            (("Something New", None, None, True), "Something New"),
        ):
            self.assertEqual(m.kind(*args), text)


if __name__ == "__main__":
    unittest.main()
