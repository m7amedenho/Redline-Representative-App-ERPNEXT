"""Run with python -m unittest discover -s erpnext/red_app_patch."""
import json
from pathlib import Path
import sys
import types
import unittest

from test_policy import policy

HERE = Path(__file__).parent


def load(name):
    module = types.ModuleType(name)
    source = (HERE / f"{name}.py").read_text(encoding="utf8")
    fake = types.SimpleNamespace(whitelist=lambda **_: lambda f: f)
    kept = sys.modules.get("frappe")
    sys.modules["frappe"] = fake
    try:
        exec(compile(source, name, "exec"), module.__dict__)
    finally:
        if kept is None:
            del sys.modules["frappe"]
        else:
            sys.modules["frappe"] = kept
    return module


def moved(a, b):
    return json.dumps({"changed": [["workflow_state", a, b]]})


class PathTests(unittest.TestCase):
    def setUp(self):
        self.path = load("document_path")

    def test_moves_in_order_and_broken_rows_left_out(self):
        moves = self.path.read_moves([
            ("rep", 1, moved("مسودة", "في انتظار الحسابات")), ("x", 2, None), ("x", 3, "{"),
            ("x", 4, moved("معتمد نهائيا", "")), ("acc", 5, moved("في انتظار الحسابات", "مرفوض"))])
        self.assertEqual([(m["user"], m["to"]) for m in moves], [("rep", "في انتظار الحسابات"), ("acc", "مرفوض")])

    def test_an_imported_customer_is_for_whoever_sent_it(self):
        moves = self.path.read_moves([
            ("first", 1, moved("مسودة", "في انتظار الحسابات")), ("acc", 2, moved("في انتظار الحسابات", "مطلوب تعديل")),
            ("rep", 3, moved("مطلوب تعديل", "في انتظار الحسابات")), ("Administrator", 4, moved("في انتظار الحسابات", "معتمد نهائيا"))])
        self.assertEqual(self.path.writer("Administrator", moves), "rep")
        self.assertEqual(self.path.writer("owner", moves), "owner")
        self.assertEqual(self.path.writer("Administrator", []), "Administrator")


    def test_who_it_goes_to_next(self):
        known = {"في انتظار مدير المنطقة", "في انتظار الحسابات", "في انتظار المدير العام"}
        states = ["مسودة", "في انتظار مدير المنطقة", "في انتظار الحسابات", "في انتظار المدير العام", "مطلوب تعديل", "مرفوض"]
        ahead = lambda stage: self.path.stages_ahead(states, stage, known)
        self.assertEqual(ahead("في انتظار مدير المنطقة"), ["في انتظار الحسابات", "في انتظار المدير العام"])
        self.assertEqual(len(ahead("مسودة")), 3)
        self.assertEqual(len(ahead("مطلوب تعديل")), 3)
        self.assertEqual(ahead("مرفوض"), [])
        self.assertEqual(ahead("في انتظار المدير العام"), [])


class TitleTests(unittest.TestCase):
    def test_only_a_title_nobody_wrote(self):
        write = load("request_title").write

        class Doc(dict):
            __getattr__ = dict.get
            __setattr__ = dict.__setitem__

        def title(old):
            doc = Doc(title=old, material_request_type="Material Transfer", items=[{"item_name": "خيار"}, {"item_code": "ك-1"}])
            write(doc)
            return doc.title

        self.assertEqual(title(None), "طلب تحويل مواد لـ خيار، ك-1")
        self.assertEqual(title("Material Transfer Request for خيار"), "طلب تحويل مواد لـ خيار، ك-1")
        self.assertEqual(title("عنوان كتبه المستخدم"), "عنوان كتبه المستخدم")


class NoticeTests(unittest.TestCase):
    def test_approval_reaches_everyone_who_took_part(self):
        choose = policy("field_delivery", {"channels", "STAGES", "CORRECTION"})["channels"]
        self.assertEqual(choose("rep", "معتمد نهائيا", ["region"], [], False), {"rep": "update", "region": "update"})

    def test_the_end_of_it_is_heard_the_steps_are_silent(self):
        title = policy("fcm", {"push_title", "WORKFLOW_DOCTYPES", "ENDED"})["push_title"]
        self.assertEqual(title("معتمد نهائيا • عميل محل النور", "Customer"), "معتمد نهائيا - عميل محل النور")
        self.assertEqual(title("مرفوض • فاتورة 1", "Sales Invoice"), "مرفوض - فاتورة 1")
        self.assertEqual(title("تم التعديل • فاتورة 1", "Sales Invoice"), "تم التعديل • فاتورة 1")
        self.assertEqual(title("عليك الدور • فاتورة 1", "Sales Invoice"), "عليك الدور • فاتورة 1")


if __name__ == "__main__":
    unittest.main()
