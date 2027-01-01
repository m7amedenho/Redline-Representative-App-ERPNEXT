"""Run with python -m unittest discover -s erpnext/red_app_patch."""
from datetime import date
import unittest

from test_policy import policy


class Row(dict):
    __getattr__ = dict.get


class LateTests(unittest.TestCase):
    def test_which_orders_are_late(self):
        code = policy("late_orders", {"is_late", "CLOSED", "WAITING"})
        code["is_late"].__globals__.update(getdate=lambda d: d, cint=lambda v: int(v or 0), flt=lambda v: float(v or 0))
        day = date(2027, 1, 2)

        def late(**changed):
            return code["is_late"](Row({"delivery_date": date(2026, 12, 30), "docstatus": 1, "status": "To Deliver and Bill",
                                        "per_delivered": 40, "workflow_state": "معتمد نهائيا", **changed}), day)

        self.assertTrue(late())
        self.assertTrue(late(docstatus=0, workflow_state="في انتظار الحسابات"))
        self.assertFalse(late(delivery_date=day))
        self.assertFalse(late(delivery_date=None))
        self.assertFalse(late(per_delivered=100))
        self.assertFalse(late(status="Closed"))
        self.assertFalse(late(skip_delivery_note=1))
        self.assertFalse(late(docstatus=0, workflow_state="مرفوض"))
        self.assertFalse(late(docstatus=0, workflow_state="مسودة"))
        self.assertFalse(late(docstatus=2))


if __name__ == "__main__":
    unittest.main()
