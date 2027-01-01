"""Offline: python -B -m unittest discover -s erpnext/red_app_patch -p test_service_watch.py"""
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest import mock

frappe = types.ModuleType("frappe")
utils = types.ModuleType("frappe.utils")
utils.now_datetime = None
spec = importlib.util.spec_from_file_location("sw", pathlib.Path(__file__).with_name("service_watch.py"))
m = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"frappe": frappe, "frappe.utils": utils, "requests": types.ModuleType("requests")}):
    spec.loader.exec_module(m)


class WatchTest(unittest.TestCase):
    def setUp(self):
        self.state, self.now = {}, 1_000_000
        self.check()

    def check(self, boot="A", up=9999, answers=True, hour=12, after=300):
        self.now += after
        return m.step(self.state, self.now, boot, up, answers, hour)

    def test_an_ordinary_day_says_nothing(self):
        self.assertFalse(any(self.check() for _ in range(20)))

    def test_a_restart_is_told_once_when_it_has_settled(self):
        self.assertFalse(self.check("B", up=60))
        self.assertTrue(self.check("B", up=360))
        self.assertFalse(any(self.check("B") for _ in range(20)))

    def test_it_waits_until_the_site_answers(self):
        self.assertFalse(self.check("B", answers=False))
        self.assertTrue(self.check("B"))

    def test_the_line_cut_without_a_restart(self):
        self.assertFalse(self.check(answers=False) or self.check(answers=False))
        self.assertTrue(self.check())

    def test_one_missed_check_is_no_outage(self):
        self.assertFalse(self.check(answers=False) or self.check() or self.check(answers=False) or self.check())

    def test_a_flickering_line_brings_one_notice(self):
        self.assertTrue(self.check("B"))
        self.assertFalse(self.check("C") or self.check("D"))
        self.assertTrue(self.check("E", after=3600))

    def test_nobody_is_woken_nor_told_in_the_morning(self):
        self.assertFalse(self.check("B", hour=3))
        self.assertFalse(self.check("B", hour=8))


if __name__ == "__main__":
    unittest.main()
