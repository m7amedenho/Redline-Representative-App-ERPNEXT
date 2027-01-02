"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_comment_notices.py"""
import importlib.util
import pathlib
import re
import sys
import types
import unittest
from unittest import mock


class Row(dict):
    __getattr__ = dict.get


frappe = types.ModuleType("frappe")
utils = types.ModuleType("frappe.utils")
utils.strip_html = lambda t: re.sub(r"<[^>]*>", "", t)
spec = importlib.util.spec_from_file_location("cn", pathlib.Path(__file__).with_name("comment_notices.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(m)


class CommentTest(unittest.TestCase):
    def test_who_is_told(self):
        self.assertEqual(
            m.recipients("rep", ["office", "manager"], {"manager"}, None, "manager", []), ["office", "rep"])
        # Named with @: ERPNext told them already.
        self.assertEqual(m.recipients("rep", [], {"manager"}, None, "office", ["rep"]), ["manager"])
        # An imported customer belongs to nobody; its line has a rep.
        self.assertEqual(m.recipients("Administrator", ["Guest"], set(), "rep", "office", []), ["rep"])
        # Whoever commented hears of the answer, Administrator too, with no @ in it.
        self.assertEqual(m.recipients("rep", ["Administrator", "office"], set(), None, "rep", []), ["Administrator", "office"])

    def test_the_named_are_read_from_the_comment(self):
        self.assertEqual(m.mentioned('<span class="mention" data-id="a@b.c">@A</span> x'), {"a@b.c"})
        self.assertEqual(m.mentioned(None), set())

    def test_wording(self):
        said = m.wording("مدير", "فاتورة المبيعات", "INV-1", "محل", "<p>راجع  السعر — الآن</p>")
        self.assertEqual(said, "تعليق من مدير على فاتورة المبيعات INV-1 (محل): راجع السعر - الآن")
        # " • " would make the phone show it silently.
        self.assertNotIn("•", said)
        self.assertLess(len(m.wording("م", "ف", "I", None, "س" * 900)), 180)

    def test_only_real_comments(self):
        sent = []
        frappe.enqueue = lambda *a, **k: sent.append(k["comment"])
        for name, kind, doctype in (("1", "Comment", "Sales Invoice"), ("2", "Info", "Sales Invoice"),
                                    ("3", "Comment", "Issue"), ("4", "Comment", "Stock Reconciliation"), ("5", "Comment", None)):
            m.comment_added(Row(name=name, comment_type=kind, reference_doctype=doctype, reference_name="X"))
        self.assertEqual(sent, ["1", "3", "4"])


if __name__ == "__main__":
    unittest.main()
