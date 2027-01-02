"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_team_treasury.py"""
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
path = types.ModuleType("red_app.document_path")
path.picture = lambda user: "face of " + user
field = types.ModuleType("red_app.field_operations")
field.add_balances = field.ledger_order = None
team = types.ModuleType("red_app.mobile_team")
team.team_scope = None
spec = importlib.util.spec_from_file_location("mtt", pathlib.Path(__file__).with_name("mobile_team_treasury.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils,
                                   "red_app": types.ModuleType("red_app"), "red_app.mobile_team": team,
                                   "red_app.document_path": path, "red_app.field_operations": field}):
    spec.loader.exec_module(m)


class AssignTest(unittest.TestCase):
    def test_only_the_reps_own(self):
        reps = [{"name": "A", "employee": "E1", "custom_user": "a"},
                {"name": "B", "employee": None, "custom_user": None},
                {"name": "C", "employee": "E3", "custom_user": "c"},
                {"name": "Boss", "employee": "E9", "custom_user": "boss"}]
        boxes = [{"name": n} for n in ("cash", "bank", "other", "unlinked", "boss box")]
        got = m.assign(reps, boxes, {"cash": {"E1"}, "other": {"E7"}, "boss box": {"E9"}, "unlinked": {None}},
                       {"bank": {"a", "c"}, "unlinked": {None}}, "boss")
        self.assertEqual({k: [t["name"] for t in v] for k, v in got.items()},
                         {"A": ["cash", "bank"], "B": [], "C": ["bank"]})


if __name__ == "__main__":
    unittest.main()
