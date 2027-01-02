"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_memos.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.session = types.SimpleNamespace(user="manager")
frappe.db = types.SimpleNamespace(escape=lambda v: f"'{v}'")
ROLES = {"manager": ["WF - Region Manager"], "both": ["Region Manager", "WF - General Manager"], "rep": ["WF - Sales Rep"]}
FIELDS = {"custom_skip_region_manager"}
frappe.get_meta = lambda doctype: types.SimpleNamespace(has_field=lambda name: name in FIELDS)
frappe.get_roles = lambda user: ROLES[user]
spec = importlib.util.spec_from_file_location("memos", pathlib.Path(__file__).with_name("memos.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe}):
    spec.loader.exec_module(m)


class MemoTest(unittest.TestCase):
    def test_who_is_told(self):
        general = ["boss", "Administrator"]
        self.assertEqual(m.recipients("rep", ["manager"], general, 0), ["boss", "manager"])
        self.assertEqual(m.recipients("rep", ["manager"], general, 1), ["boss"])
        self.assertEqual(m.recipients("rep", [], general, 0), ["boss"])
        self.assertEqual(m.recipients("boss", [], general, 0), [])

    def test_a_memo_past_the_manager_is_hidden_from_him_only(self):
        memo = {m.SKIP: 1, "owner": "rep"}
        self.assertEqual([m.has_permission(memo, user=u) for u in ("manager", "both", "rep")], [False, True, True])
        self.assertTrue(m.has_permission({**memo, "owner": "manager"}, user="manager"))
        self.assertTrue(m.has_permission({"owner": "rep"}, user="manager"))
        self.assertIn(m.SKIP, m.query("manager"))
        self.assertEqual((m.query("both"), m.query("rep")), ("", ""))

    def test_a_site_without_the_fields_is_left_alone(self):
        sent = []
        frappe.enqueue = lambda *a, **k: sent.append(k["memo"])
        doc = types.SimpleNamespace(name="I-1", customer_name="as it was")
        with mock.patch.object(m, "installed", return_value=False):
            m.fill_names(doc)
            m.added(doc)
            self.assertEqual(m.query("manager"), "")
        self.assertEqual((sent, doc.customer_name), ([], "as it was"))
        m.added(doc)
        self.assertEqual(sent, ["I-1"])

    def test_wording(self):
        self.assertEqual(m.wording("أحمد", "محل النور", "شكوى — سعر"), "مذكرة جديدة من أحمد بخصوص العميل محل النور: شكوى - سعر")
        self.assertEqual(m.wording("أحمد", None, "طلب"), "مذكرة جديدة من أحمد: طلب")
        self.assertLessEqual(len(m.wording("أ", "ب", "س" * 400)), 140)


if __name__ == "__main__":
    unittest.main()
