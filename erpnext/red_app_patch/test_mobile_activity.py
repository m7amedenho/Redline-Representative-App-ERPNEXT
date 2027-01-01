"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_mobile_activity.py"""
import importlib.util
import json
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.cint = utils.flt = utils.getdate = utils.now_datetime = None
spec = importlib.util.spec_from_file_location("ma", pathlib.Path(__file__).with_name("mobile_activity.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)


def person(name, user, group, lft, rgt, employee=None):
    return {"name": name, "custom_user": user, "is_group": group, "lft": lft, "rgt": rgt, "employee": employee}


PEOPLE = [person("Root", None, 1, 1, 14), person("North", "north", 1, 2, 7), person("N1", "n1", 0, 3, 4),
          person("N2", "n2", 0, 5, 6, "LEFT"), person("South", "south", 1, 8, 11), person("S1", "s1", 0, 9, 10),
          person("Alone", "alone", 0, 12, 13)]


class ActivityTest(unittest.TestCase):
    def names(self, user, *roles, inactive=()):
        return [p["name"] for p in m.in_scope(PEOPLE, user, set(roles), inactive)]

    def test_everyone_sees_only_their_own(self):
        self.assertEqual(self.names("n1", "WF - Sales Rep"), ["N1"])
        self.assertEqual(self.names("north", "WF - Region Manager"), ["North", "N1", "N2"])
        self.assertEqual(self.names("north", "WF - Region Manager", inactive={"LEFT"}), ["North", "N1"])
        self.assertEqual(self.names("alone", "WF - Region Manager"), ["Alone"])
        self.assertEqual(self.names("boss", "WF - General Manager"), ["North", "N1", "N2", "South", "S1", "Alone"])
        self.assertEqual(self.names("stranger", "WF - Region Manager"), [])
        self.assertEqual(self.names(None, "WF - Sales Rep"), [])

    def test_point(self):
        geo = lambda *c: json.dumps({"features": [{"geometry": {"type": "Point", "coordinates": c}}]})
        self.assertEqual(m.point_of(geo(31.5, 26.5)), [26.5, 31.5])
        for bad in (None, "", "x", "[]", "{}", geo(1), geo("a", "b"), geo(500, 1), '{"features":[{}]}'):
            self.assertIsNone(m.point_of(bad), bad)

    def test_totals_leave_out_pending_sales(self):
        visits = [{"sales_person": "A", "customer": c, "visit_type": t} for c, t in (("1", "x"), ("1", "y"), ("2", "x"))]
        sales = [{"sales_person": "A", "amount": 10, "pending": False}, {"sales_person": "A", "amount": 5, "pending": True},
                 {"sales_person": "B", "amount": 7, "pending": False}, {"sales_person": "A", "amount": -3, "pending": False}]
        visits[0]["visit_type"] = "x، z"  # one visit for two things
        operations = types.ModuleType("red_app.field_operations")
        operations.split_visit_types = lambda value: [part.strip() for part in value.split("،")]
        with mock.patch.dict(sys.modules, {"red_app": types.ModuleType("red_app"), "red_app.field_operations": operations}):
            totals = m.totals("A", visits, [{"sales_person": "A", "amount": 4}], sales)
        self.assertEqual(totals,
                         {"visits": 3, "customers": 2, "types": {"x": 2, "z": 1, "y": 1}, "collections": 4, "sales": 7})

    def test_site_refuses_a_visit_without_a_place(self):
        def refused(location, role="WF - Sales Rep"):
            def throw(message):
                raise PermissionError(message)
            fake = types.SimpleNamespace(session=types.SimpleNamespace(user="u"), get_all=lambda dt, filters, limit: [1] if role in filters["role"][1] else [], throw=throw)
            try:
                exec(m.LOCATION_CODE, {"frappe": fake, "doc": types.SimpleNamespace(location=location)})
            except PermissionError:
                return True
            return False
        self.assertTrue(refused(None))
        self.assertTrue(refused('{"features": []}'))
        self.assertFalse(refused('{"features":[{"geometry":{"type": "Point","coordinates":[1,2]}}]}'))
        self.assertFalse(refused(None, "System Manager"))


if __name__ == "__main__":
    unittest.main()
