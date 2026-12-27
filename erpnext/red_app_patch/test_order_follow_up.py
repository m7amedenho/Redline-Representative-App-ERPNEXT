"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_order_follow_up.py"""
import datetime
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
utils = types.ModuleType("frappe.utils")
utils.cint = lambda v: int(v or 0)
utils.getdate = lambda v: datetime.date.fromisoformat(str(v))
utils.date_diff = utils.get_datetime = utils.now_datetime = None
spec = importlib.util.spec_from_file_location("ofu", pathlib.Path(__file__).with_name("order_follow_up.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)


class FollowUpTest(unittest.TestCase):
    def test_first_warning_and_repeats(self):
        self.assertEqual([m.occurrence(d, 2, 1) for d in (-1, 1, 2, 3, 4)], [None, None, 0, 1, 2])
        self.assertEqual([m.occurrence(d, 2, 3) for d in (2, 4, 5)], [0, 0, 1])
        self.assertEqual([m.occurrence(d, 2, 0) for d in (2, 50)], [0, 0])

    def test_text(self):
        self.assertEqual(m.fill("{order} {days} {other}", {"order": "SO-1", "days": 3}), "SO-1 3 {other}")

    def test_away(self):
        today = datetime.date(2026, 12, 27)
        row = lambda a, b=None: types.SimpleNamespace(user="z", from_date=a, to_date=b)
        self.assertFalse(m.away("z", today, [], set(), set()))
        self.assertTrue(m.away("z", today, [], {"z"}, set()))
        self.assertTrue(m.away("z", today, [], set(), {"z"}))
        self.assertTrue(m.away("z", today, [row("2026-12-01")], set(), set()))
        self.assertTrue(m.away("z", today, [row("2026-12-27", "2026-12-27")], set(), set()))
        self.assertFalse(m.away("z", today, [row("2026-12-28")], set(), set()))
        self.assertFalse(m.away("z", today, [row("2026-12-01", "2026-12-26")], set(), set()))
        self.assertFalse(m.away("e", today, [row("2026-12-01")], set(), set()))


if __name__ == "__main__":
    unittest.main()
