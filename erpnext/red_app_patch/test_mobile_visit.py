"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_visit.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.flt = utils.getdate = None
activity = types.ModuleType("red_app.mobile_activity")
activity._scope = None
spec = importlib.util.spec_from_file_location("mv", pathlib.Path(__file__).with_name("mobile_visit.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils, "red_app": types.ModuleType("red_app"),
                                   "red_app.mobile_activity": activity}):
    spec.loader.exec_module(m)

ROWS = [{"name": "P1", "paper": None}, {"name": "P2", "paper": " 77 "}]


class VisitTest(unittest.TestCase):
    def names(self, linked, paper):
        return [[r["name"] for r in part] for part in m.split_receipts(ROWS, linked, paper)]

    def test_receipts(self):
        self.assertEqual(self.names("P1", "77"), [["P1"], ["P2"]])  # the link wins
        self.assertEqual(self.names(None, "77"), [["P2"], ["P1"]])
        self.assertEqual(self.names(None, ""), [[], ["P1", "P2"]])  # no number never matches no number
        self.assertEqual(self.names("GONE", "9"), [[], ["P1", "P2"]])


if __name__ == "__main__":
    unittest.main()
