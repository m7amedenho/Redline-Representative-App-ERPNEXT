import unittest

from test_policy import policy

choose = policy("company_choice", {"choose"})["choose"]
ALL = ["بذور", "مبيدات", "المشتل"]


class CompanyChoiceTests(unittest.TestCase):
    def test_nothing_picked_is_the_default(self):
        self.assertEqual(choose(ALL, "", "بذور"), "بذور")

    def test_picked(self):
        self.assertEqual(choose(ALL, "مبيدات", "بذور"), "مبيدات")

    def test_outside_the_permissions_is_refused(self):
        for names in (["بذور"], []):
            with self.assertRaises(ValueError):
                choose(names, "مبيدات", "بذور")

    def test_one_company_needs_no_default(self):
        self.assertEqual(choose(["المشتل"], "", None), "المشتل")

    def test_unknown_is_not_guessed(self):
        self.assertIsNone(choose(ALL, "", None))
        self.assertIsNone(choose(ALL, "", "أخرى"))
        self.assertIsNone(choose([], "", "بذور"))


if __name__ == "__main__":
    unittest.main()
