"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_visit_day.py"""
import ast
import importlib.util
import pathlib
import sys
import types
import unittest
from datetime import datetime
from unittest import mock

HERE = pathlib.Path(__file__).parent


class Refused(Exception):
    pass


def throw(message, *_):
    raise Refused(message)


frappe = types.ModuleType("frappe")
frappe.throw = throw
utils = types.ModuleType("frappe.utils")
utils.get_datetime = lambda value: value if isinstance(value, datetime) else datetime.fromisoformat(value)
utils.getdate = utils.now_datetime = None

# The rules about the types, out of field_operations itself.
OPTIONS = ["متابعة", "تنشيط", "تجارب", "تحصيل", "بيع", "استهداف عميل جديد"]
source = ast.parse((HERE / "field_operations.py").read_text(encoding="utf-8"))
wanted = {"split_visit_types", "checked_visit_type", "AND", "NEW_CUSTOMER_VISIT"}
source.body = [n for n in source.body if getattr(n, "name", None) in wanted
               or isinstance(n, ast.Assign) and getattr(n.targets[0], "id", None) in wanted]
operations = types.ModuleType("red_app.field_operations")
operations.visit_type_options, operations.frappe = lambda: OPTIONS, frappe
exec(compile(source, "field_operations.py", "exec"), operations.__dict__)

MODULES = {"frappe": frappe, "frappe.utils": utils, "red_app": types.ModuleType("red_app"), "red_app.field_operations": operations}
spec = importlib.util.spec_from_file_location("vd", HERE / "visit_day.py")
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, MODULES):
    spec.loader.exec_module(m)


class Doc(dict):
    __getattr__ = dict.get
    __setattr__ = dict.__setitem__

    def append(self, field, row):
        self.setdefault(field, []).append(Doc(row))


def stop(at, kind, notes=None, **more):
    return {"visit_datetime": utils.get_datetime(f"2027-01-01 {at}"), "visit_type": kind, "notes": notes, "request_key": "k",
            "receipt_number": None, "location": None, "reference_doctype": None, "reference_name": None, **more}


def visit(*args, **more):
    return Doc(stop(*args, **more), name="CV-1")


def add(doc, *args, **more):
    with mock.patch.dict(sys.modules, MODULES):
        m.add(doc, stop(*args, **more))
    return doc


class DayTest(unittest.TestCase):
    def test_hours(self):
        for at, said in (("00:05", "12:05 ص"), ("09:07", "9:07 ص"), ("12:00", "12:00 م"), ("23:59", "11:59 م")):
            self.assertEqual(m.hour(f"2027-01-01 {at}"), said)

    def test_second_time_keeps_both(self):
        doc = add(visit("10:15", "متابعة", "سأل"), "13:05", "تحصيل", receipt_number="7", reference_doctype="Payment Entry", reference_name="P1")
        self.assertEqual(doc.notes, "10:15 ص | متابعة: سأل\n1:05 م | تحصيل")
        self.assertEqual((doc.visit_type, doc.receipt_number, doc.reference_name), ("متابعة، تحصيل", "7", "P1"))
        self.assertEqual((doc.visit_datetime.hour, [s.idx for s in doc.stops]), (10, [1, 2]))
        add(doc, "15:00", "تحصيل", receipt_number="8", reference_doctype="Payment Entry", reference_name="P2")
        self.assertEqual((doc.receipt_number, doc.reference_name, len(doc.stops)), ("7، 8", "P1", 3))

    def test_one_sent_late_goes_first(self):
        doc = add(visit("15:00", "بيع", "ب"), "09:00", "تنشيط", "أ")
        self.assertEqual((doc.visit_datetime.hour, doc.notes), (9, "9:00 ص | تنشيط: أ\n3:00 م | بيع: ب"))

    def test_words_of_the_office_stay(self):
        doc = add(visit("10:00", "بيع"), "11:00", "بيع")
        doc.notes = "كتبها المكتب"
        self.assertEqual(add(doc, "12:00", "بيع", "ج").notes, "كتبها المكتب\n12:00 م | بيع: ج")

    def test_many_papers_fit(self):
        doc = visit("08:00", "تحصيل", receipt_number="0" * 50)
        for n in range(1, 6):
            add(doc, f"1{n}:00", "تحصيل", receipt_number=str(n) * 50)
        self.assertLessEqual(len(doc.receipt_number), 140)
        self.assertEqual(len(doc.stops), 6)


class TypesTest(unittest.TestCase):
    def test_types(self):
        check = operations.checked_visit_type
        self.assertEqual(check("تحصيل، تجارب،تحصيل"), "تجارب، تحصيل")
        self.assertEqual(check("استهداف عميل جديد"), "استهداف عميل جديد")
        for bad in (None, "", "غير موجود", "بيع، غير موجود", "بيع، استهداف عميل جديد"):
            self.assertRaises(Refused, check, bad)


if __name__ == "__main__":
    unittest.main()
