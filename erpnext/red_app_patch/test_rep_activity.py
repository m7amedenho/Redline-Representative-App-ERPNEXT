"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_rep_activity.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
frappe.whitelist = lambda *a, **k: (lambda f: f)
utils = types.ModuleType("frappe.utils")
utils.flt = utils.fmt_money = utils.formatdate = None
spec = importlib.util.spec_from_file_location("rep_activity", pathlib.Path(__file__).with_name("rep_activity.py"))
r = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils}):
    spec.loader.exec_module(r)


class Doc(dict):
    doctype, name = "Sales Order", "SO-1"

    def get_doc_before_save(self):
        return self["before"]


def calls(code, state, before):
    sent = []
    fake = types.SimpleNamespace(call=lambda method, **kw: sent.append(kw["name"]))
    exec(code, {"frappe": fake, "doc": Doc(workflow_state=state, before=before)})
    return len(sent)


class RepActivityTest(unittest.TestCase):
    def test_readers(self):
        self.assertEqual(r.readers(["m"], ["acc", "gm", "acc", "rep"], {"m"}, {"rep"}), ["acc", "gm"])
        self.assertEqual(r.readers([], ["gm", "gm"], set(), set()), ["gm"])

    def test_announced_once_when_sent(self):
        code = r.scripts()["Rep activity - Sales Order - Sent"][2]
        waiting, draft = "في انتظار مدير المنطقة", {"workflow_state": r.DRAFT}
        self.assertEqual(calls(code, r.DRAFT, None), 0)
        self.assertEqual(calls(code, None, None), 0)
        self.assertEqual(calls(code, waiting, None), 1)
        self.assertEqual(calls(code, waiting, draft), 1)
        self.assertEqual(calls(code, "في انتظار الحسابات", {"workflow_state": waiting}), 0)

    def test_subject(self):
        self.assertEqual(r.subject("مصروف", "أ", ""), "مصروف • أ")


if __name__ == "__main__":
    unittest.main()
