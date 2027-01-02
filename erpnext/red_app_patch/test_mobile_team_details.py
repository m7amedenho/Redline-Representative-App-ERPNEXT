"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_team_details.py"""
import calendar
import importlib.util
import pathlib
import sys
import types
import unittest
from datetime import date
from unittest import mock


def add_months(day, n):
    month = day.month - 1 + n
    year, month = day.year + month // 12, month % 12 + 1
    return date(year, month, min(day.day, calendar.monthrange(year, month)[1]))


frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
frappe.PermissionError = PermissionError


def throw(message, kind=ValueError):
    raise kind(message)


frappe.throw = throw
utils = types.ModuleType("frappe.utils")
utils.getdate = lambda d=None: date.fromisoformat(d) if isinstance(d, str) else d or date(2026, 12, 20)
utils.add_months = add_months
utils.flt = lambda v, p=None: round(float(v or 0), p) if p is not None else float(v or 0)
utils.get_datetime = utils.now_datetime = None
path = types.ModuleType("red_app.document_path")
path.picture = lambda user: "face of " + user
team = types.ModuleType("red_app.mobile_team")
team.dashboard = None
team.team_scope = None
spec = importlib.util.spec_from_file_location("mtd", pathlib.Path(__file__).with_name("mobile_team_details.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils,
                                   "red_app": types.ModuleType("red_app"), "red_app.mobile_team": team,
                                   "red_app.document_path": path}):
    spec.loader.exec_module(m)


class PeriodTest(unittest.TestCase):
    def test_a_month_going_on_is_compared_with_as_many_days(self):
        self.assertEqual(m.period(None, "2026-12-20"),
                         (date(2026, 12, 1), date(2027, 1, 1), date(2026, 11, 1), date(2026, 11, 21)))

    def test_a_finished_month_is_compared_with_a_whole_one(self):
        self.assertEqual(m.period("2026-10-05", "2026-12-20"),
                         (date(2026, 10, 1), date(2026, 11, 1), date(2026, 9, 1), date(2026, 10, 1)))

    def test_the_end_of_a_long_month_does_not_run_into_this_one(self):
        self.assertEqual(m.period(None, "2027-03-30")[2:], (date(2027, 2, 1), date(2027, 3, 1)))


class DaysTest(unittest.TestCase):
    def test_every_day_up_to_today(self):
        rows = m.days_of(date(2026, 12, 1), date(2027, 1, 1), date(2026, 12, 3),
                         ("sales", {date(2026, 12, 2): 5}), ("visits", {}))
        self.assertEqual(rows, [{"date": f"2026-12-0{d}", "sales": 5 if d == 2 else 0, "visits": 0} for d in (1, 2, 3)])


class OverviewTest(unittest.TestCase):
    def test_each_rep_comes_with_a_picture(self):
        reps = [{"name": "A", "custom_user": "a"}, {"name": "B", "custom_user": None}]
        with mock.patch.multiple(m, team_scope=lambda: ("C", reps), now_datetime=lambda: "now",
                                 dashboard=lambda month: {"reps": [{"sales_person": "A"}, {"sales_person": "B"}]},
                                 _args=lambda *a: ([], {}), _extras=lambda *a: {"A": {"cash": 5}}, _days=lambda a: [],
                                 _items=lambda a: [], _buyers=lambda a: [], _debtors=lambda a: []):
            self.assertEqual(m.overview()["reps"], [{"sales_person": "A", "cash": 5, "picture": "face of a"},
                                                    {"sales_person": "B", "picture": None}])


class MemberTest(unittest.TestCase):
    def test_a_rep_outside_the_team_is_refused(self):
        with mock.patch.object(m, "team_scope", lambda: ("C", [{"name": "A"}])):
            with self.assertRaises(PermissionError):
                m.member("B")


if __name__ == "__main__":
    unittest.main()
