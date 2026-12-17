"""Run with python -m unittest discover -s erpnext/red_app_patch."""
import ast
from pathlib import Path
import unittest

def policy(filename, names):
    tree=ast.parse(Path(__file__).with_name(filename+".py").read_text(encoding="utf8"))
    tree.body=[node for node in tree.body if isinstance(node,ast.FunctionDef) and node.name in names
               or isinstance(node,ast.Assign) and node.targets[0].id in names]
    ns={}
    exec(compile(tree,filename,"exec"),ns)
    return ns


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        self.choose=policy("field_delivery",{"channels","STAGES","CORRECTION"})["channels"]

    def test_stop_at_region(self):
        self.assertEqual(self.choose("rep","في انتظار مدير المنطقة",[],["region"],False),{"region":"action"})
        self.assertEqual(self.choose("rep","مرفوض",["region"],[],False),{"rep":"update","region":"update"})

    def test_revision_one_action(self):
        self.assertEqual(self.choose("rep","مطلوب تعديل",["rep","region","accounts"],[],False),
                         {"rep":"revision","region":"update","accounts":"update"})

    def test_edit_does_not_reach_future_roles(self):
        self.assertEqual(self.choose("rep","في انتظار الحسابات",["region","accounts"],["accounts"],True),
                         {"rep":"update","region":"update","accounts":"action"})

    def test_one_actor_even_with_multiple_roles(self):
        self.assertEqual(self.choose("rep","في انتظار الحسابات",[],["accounts","accounts"],False),{"accounts":"action"})

class ExpenseTests(unittest.TestCase):
    def test_approver_is_active_authorized_and_independent(self):
        valid = policy("field_operations", {"valid_expense_approver"})["valid_expense_approver"]
        self.assertTrue(valid("accounts","rep",1,["Expense Approver"]))
        self.assertFalse(valid(None,"rep",1,["Expense Approver"]))
        self.assertFalse(valid("rep","rep",1,["Expense Approver"]))
        self.assertFalse(valid("accounts","rep",0,["Expense Approver"]))
        self.assertFalse(valid("accounts","rep",1,["Accounts User"]))
