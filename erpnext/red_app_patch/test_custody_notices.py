"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_custody_notices.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.flt = lambda v: float(v or 0)
utils.fmt_money = utils.formatdate = lambda v, *a, **k: str(v)
spec = importlib.util.spec_from_file_location(
    "custody_notices", pathlib.Path(__file__).with_name("custody_notices.py"))
c = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(c)

OWNERS = {"cash": {"rep"}, "bank": {"rep"}, "cash2": {"rep2"}}


class CustodyTest(unittest.TestCase):
    def test_money_to_office(self):
        self.assertEqual(c.money_taken([("main", 500, 0), ("cash", 0, 500)], OWNERS),
                         {"rep": (500, ["cash"], ["main"])})

    def test_own_accounts_are_not_a_deduction(self):
        self.assertEqual(c.money_taken([("bank", 500, 0), ("cash", 0, 500)], OWNERS), {})

    def test_money_given_to_rep(self):
        self.assertEqual(c.money_taken([("cash", 500, 0), ("main", 0, 500)], OWNERS), {})

    def test_two_reps_in_one_entry(self):
        got = c.money_taken([("main", 700, 0), ("cash", 0, 500), ("cash2", 0, 200)], OWNERS)
        self.assertEqual({u: v[0] for u, v in got.items()}, {"rep": 500, "rep2": 200})

    def test_goods(self):
        cars = {"car": "rep", "car2": "rep2"}
        rows = [{"s_warehouse": "car", "t_warehouse": "store"}, {"s_warehouse": "car", "t_warehouse": "car"},
                {"s_warehouse": "store", "t_warehouse": "car"}, {"s_warehouse": "car2"}]
        self.assertEqual(c.goods_taken(rows, cars), {"rep": rows[:1], "rep2": rows[3:]})

    def test_items_are_summed_and_shortened(self):
        rows = [dict(item_name=n, qty=q, uom="عبوة") for n, q in (("أ", 1), ("أ", 2.5), ("ب", 1), ("ج", 1))]
        self.assertEqual(c.item_list(rows, 2), "أ (3.5 عبوة)، ب (1 عبوة) و1 غيرهم")


if __name__ == "__main__":
    unittest.main()
