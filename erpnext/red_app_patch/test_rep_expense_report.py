"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_rep_expense_report.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.flt = lambda v, *a: float(v or 0)
utils.getdate = utils.today = lambda *a: None
vehicle = types.ModuleType("red_app.vehicle_report")
vehicle.TYPES, vehicle.SCRIPT, vehicle._column, vehicle._many = {}, "", None, None
spec = importlib.util.spec_from_file_location(
    "rep_expense_report", pathlib.Path(__file__).with_name("rep_expense_report.py"))
r = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils,
                                   "red_app": types.ModuleType("red_app"), "red_app.vehicle_report": vehicle}):
    spec.loader.exec_module(r)

ROWS = [dict(expense_type="وجبات", amount=100, posting_date="2026-12-01", employee_name="أ", month="2026-12"),
        dict(expense_type="طريق", amount=300, posting_date="2026-12-01", employee_name="ب", month="2026-12"),
        dict(expense_type="وجبات", amount=100, posting_date="2026-11-05", employee_name="أ", month="2026-11")]


class RepExpenseReportTest(unittest.TestCase):
    def test_types_and_totals(self):
        kinds = r.types_of(ROWS)
        self.assertEqual(kinds, ["طريق", "وجبات"])
        self.assertEqual(r.totals(ROWS, kinds),
                         dict(type_0=300, type_1=200, amount=500, count=3, per_day=250))

    def test_groups_add_up(self):
        kinds = r.types_of(ROWS)
        people = r.grouped(ROWS, "employee_name", kinds)
        self.assertEqual([(g["group"], g["amount"], g["share"]) for g in people], [("ب", 300, 60), ("أ", 200, 40)])
        self.assertEqual([g["group"] for g in r.grouped(ROWS, "month", kinds)], ["2026-11", "2026-12"])

    def test_nothing(self):
        self.assertEqual(r.totals([], []), dict(amount=0, count=0, per_day=None))


if __name__ == "__main__":
    unittest.main()
