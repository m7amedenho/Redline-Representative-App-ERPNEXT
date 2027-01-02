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

    def reason(self, owner, moves, managers, disabled):
        """escalate() for one waiting customer: why it moved on, or None."""
        doc = types.SimpleNamespace(doctype="Customer", name="C", owner=owner, workflow_state=m.REGION_PENDING, modified="now")
        path = importlib.util.spec_from_file_location("dp", pathlib.Path(__file__).with_name("document_path.py"))
        real = importlib.util.module_from_spec(path)
        frappe.whitelist = lambda **_: lambda f: f
        frappe.db = types.SimpleNamespace(sql_list=lambda *a: [])
        frappe.get_all = lambda dt, **k: list(disabled) if dt == "User" else ["C"]
        frappe.get_doc = lambda *a, **k: doc
        frappe.get_roles = lambda u: ["WF - Region Manager"]
        with mock.patch.dict(sys.modules, {"frappe": frappe}):
            path.loader.exec_module(real)
        mods = {
            "alex_app": types.ModuleType("alex_app"), "alex_app.workflows": types.ModuleType("w"),
            "alex_app.workflows.routing": types.SimpleNamespace(creator_level=lambda u: "sales_rep" if u == "rep" else None),
            "red_app": types.ModuleType("red_app"),
            "red_app.document_path": types.SimpleNamespace(moves_of=lambda *a: moves, writer=real.writer),
            "red_app.mobile_notifications": types.SimpleNamespace(manager_users=lambda u: managers if u == "rep" else []),
        }
        now = datetime.datetime(2027, 1, 2)
        settings = types.SimpleNamespace(escalate_enabled=1, unavailable_managers=[], manager_wait_hours=0)
        with mock.patch.dict(sys.modules, mods), mock.patch.object(m, "now_datetime", lambda: now), \
                mock.patch.object(m, "DOCTYPES", ("Customer",)), mock.patch.object(m, "_to_accounts") as sent:
            m.escalate(settings)
        return sent.call_args.args[1] if sent.called else None

    def test_an_imported_customer_moves_on_when_the_manager_left(self):
        sent = [{"from": "مسودة", "to": m.REGION_PENDING, "user": "rep", "at": "1"}]
        self.assertTrue(self.reason("Administrator", sent, ["boss"], {"boss"}))
        self.assertTrue(self.reason("rep", [], ["boss"], {"boss"}))
        self.assertIsNone(self.reason("Administrator", sent, ["boss"], set()))
        self.assertIsNone(self.reason("Administrator", [], ["boss"], {"boss"}))


if __name__ == "__main__":
    unittest.main()
