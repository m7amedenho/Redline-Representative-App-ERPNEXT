"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_access_settings.py"""
import importlib.util
import pathlib
import re
import sys
import types
import unittest
from unittest import mock

HERE = pathlib.Path(__file__).parent
ROWS = {
    "Redline Storekeeper": [{"company": "A", "user": "keeper", "warehouse": "Main - A"}],
    "Redline Customer Access": [{"user": "office", "customers": "عملاء الشركة"}, {"user": "accounts", "customers": "عملاء المناديب"}],
    "Redline Value Viewer": [{"user": "owner"}],
}


def load(installed=True):
    calls = []
    frappe = types.ModuleType("frappe")
    frappe.local = types.SimpleNamespace()
    frappe.db = types.SimpleNamespace(exists=lambda *a: installed)
    frappe.get_all = lambda doctype, **k: calls.append(doctype) or ROWS[doctype]
    spec = importlib.util.spec_from_file_location("acs", HERE / "access_settings.py")
    module = importlib.util.module_from_spec(spec)
    with mock.patch.dict(sys.modules, {"frappe": frappe}):
        spec.loader.exec_module(module)
    return module, calls


class AccessTest(unittest.TestCase):
    def test_reads_the_page(self):
        m, calls = load()
        self.assertEqual(m.storekeeper("A")["user"], "keeper")
        self.assertIsNone(m.storekeeper("B"))
        self.assertEqual(m.customer_scopes(), {"office": "company", "accounts": "reps"})
        self.assertEqual([m.sees_stock_value(u) for u in ("owner", "Administrator", "office")], [True, True, False])
        m.customer_scopes()
        self.assertEqual(calls.count("Redline Customer Access"), 1)
        m.forget()
        m.customer_scopes()
        self.assertEqual(calls.count("Redline Customer Access"), 2)

    def test_a_site_without_the_page(self):
        m, calls = load(installed=False)
        self.assertEqual((m.customer_scopes(), m.storekeeper("A"), m.sees_stock_value("owner")), ({}, None, False))
        self.assertEqual(calls, [])

    def test_nobody_is_named_in_the_code(self):
        for name in ("access_settings.py", "field_delivery.py", "document_path.py", "order_follow_up.py"):
            self.assertIsNone(re.search(r"@redtch|ANAHDA|فايز|زهرة|حامد|asfor\"|\"seed", (HERE / name).read_text(encoding="utf-8")), name)


if __name__ == "__main__":
    unittest.main()
