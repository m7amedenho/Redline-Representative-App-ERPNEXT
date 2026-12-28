"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_staff_orders.py"""
import datetime
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: lambda f: f
frappe.validate_and_sanitize_search_inputs = lambda f: f
utils = types.ModuleType("frappe.utils")
utils.cint = lambda v: int(v or 0)
utils.getdate = utils.get_datetime = utils.now_datetime = None
spec = importlib.util.spec_from_file_location("so", pathlib.Path(__file__).with_name("staff_orders.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)

D, DT = datetime.date, datetime.datetime
MONDAY = D(2026, 12, 28)


class StaffOrdersTest(unittest.TestCase):
    def slot(self, now, start=D(2026, 12, 1), until=None, every=1, days=(), minutes=(540, 1260)):
        return m.latest_slot(start, until, every, set(days), minutes, now)

    def test_morning_and_night(self):
        self.assertEqual(self.slot(DT(2026, 12, 28, 9, 0)), DT(2026, 12, 28, 9))
        self.assertEqual(self.slot(DT(2026, 12, 28, 20, 59)), DT(2026, 12, 28, 9))
        self.assertEqual(self.slot(DT(2026, 12, 28, 21, 3)), DT(2026, 12, 28, 21))
        self.assertEqual(self.slot(DT(2026, 12, 28, 8, 59)), DT(2026, 12, 27, 21))

    def test_just_before_midnight_is_caught_after_it(self):
        self.assertEqual(self.slot(DT(2026, 12, 28, 0, 2), minutes=(1439,)), DT(2026, 12, 27, 23, 59))

    def test_start_end_step_and_weekdays(self):
        now = DT(2026, 12, 28, 12)
        self.assertIsNone(self.slot(now, start=D(2026, 12, 29)))
        self.assertIsNone(self.slot(now, until=D(2026, 12, 26)))
        self.assertEqual(self.slot(now, until=MONDAY), DT(2026, 12, 28, 9))
        self.assertEqual(self.slot(now, start=D(2026, 12, 27), every=2), DT(2026, 12, 27, 21))
        self.assertEqual(self.slot(now, days=(0,)), DT(2026, 12, 28, 9))
        self.assertIsNone(self.slot(now, days=(2,)))

    def test_time_values(self):
        self.assertEqual(m.minutes_of(datetime.timedelta(hours=9, minutes=5)), 545)
        self.assertEqual([m.minutes_of(v) for v in ("9:05:00", "21:30", "00:00")], [545, 1290, 0])
        for wrong in ("25:00", "x", "9:75"):
            self.assertRaises(ValueError, m.minutes_of, wrong)

    def test_schedule_text(self):
        self.assertEqual(m.schedule_text(0, 1, set(), []), "مرة واحدة")
        self.assertEqual(m.schedule_text(1, 1, set(), [1260, 540]), "كل يوم الساعة 9:00 ص و9:00 م")
        self.assertEqual(m.schedule_text(1, 1, {5, 0}, [0, 720]), "كل السبت والاثنين الساعة 12:00 ص و12:00 م")
        self.assertEqual(m.schedule_text(1, 2, set(), [540], "2027-01-01"), "كل يومين الساعة 9:00 ص حتى 2027-01-01")


if __name__ == "__main__":
    unittest.main()
