"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_vehicle_report.py"""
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
spec = importlib.util.spec_from_file_location(
    "vehicle_report", pathlib.Path(__file__).with_name("vehicle_report.py"))
r = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(r)


def log(name, odometer, fuel=0, plate="A", last=0):
    return dict(name=name, odometer=odometer, fuel_qty=fuel, license_plate=plate, last_odometer=last)


class VehicleReportTest(unittest.TestCase):
    def test_distance_and_refuel(self):
        got = r.readings([log("1", 1000, 40), log("x", 50, 10, "B"), log("2", 1200), log("3", 1500, 50)])
        self.assertEqual(got["1"], (None, None, None))
        self.assertEqual(got["x"], (None, None, None))
        self.assertEqual(got["2"], (1000, 200, None))
        self.assertEqual(got["3"], (1200, 300, 500))

    def test_first_log_uses_the_reading_stored_on_it(self):
        self.assertEqual(r.readings([log("1", 1100, last=1000)])["1"], (1000, 100, None))

    def test_a_lower_reading_gives_no_distance(self):
        self.assertEqual(r.readings([log("1", 1000), log("2", 900)])["2"], (1000, None, None))

    def test_totals(self):
        t = r.totals([dict(kind=r.FUEL, amount=1000, fuel_qty=50, distance=500, refuel_km=500),
                      dict(kind=r.FUEL, amount=800, fuel_qty=40), dict(kind=r.OIL, amount=200)])
        self.assertEqual((t["amount"], t[r.FUEL], t[r.OIL], t["fuel_qty"], t["count"]), (2000, 1800, 200, 90, 3))
        self.assertEqual((t["km_per_litre"], t["cost_per_km"]), (10, 4))

    def test_no_distance_means_no_averages(self):
        t = r.totals([dict(kind=r.OIL, amount=200)])
        self.assertEqual((t["km_per_litre"], t["cost_per_km"]), (None, None))

    def test_groups(self):
        rows = [dict(kind=r.OIL, amount=5, vehicle="A"), dict(kind=r.FUEL, amount=9, vehicle=None)]
        self.assertEqual([g["group"] for g in r.grouped(rows, "vehicle")], ["غير محدد", "A"])


if __name__ == "__main__":
    unittest.main()
