import 'package:flutter_test/flutter_test.dart';
import 'package:red_erp/utils/document_facts.dart';

void main() {
  final invoice = <String, dynamic>{
    'doctype': 'Sales Invoice',
    'docstatus': 0,
    'posting_date': '2026-12-20',
    'due_date': '2027-01-20',
    'grand_total': 500,
    'outstanding_amount': 0,
    'custom_رقم_الفاتورة_الورقية': '55',
    'remarks': 'No Remarks',
    'terms': '<p>الدفع نقدًا</p>',
  };

  test('an invoice without a schedule still says when it is due', () {
    expect(dueDatesOf(invoice), [
      {'due_date': '2027-01-20', 'outstanding': 500},
    ]);
    expect(
      dueDatesOf({
        ...invoice,
        'docstatus': 1,
        'outstanding_amount': 200,
      }).single['outstanding'],
      200,
    );
    expect(dueDatesOf({...invoice, 'is_return': 1}), isEmpty);
    expect(dueDatesOf({'doctype': 'Customer'}), isEmpty);
  });

  test('the dates of a schedule come before the single one', () {
    expect(
      dueDatesOf({
        ...invoice,
        'payment_schedule': [
          {'due_date': '2027-01-01'},
          {'due_date': '2027-02-01'},
        ],
      }).map((r) => r['due_date']),
      ['2027-01-01', '2027-02-01'],
    );
  });

  test('only what is known is told', () {
    final facts = Map.fromEntries([
      for (final (name, value) in documentFacts(invoice)) MapEntry(name, value),
    ]);
    expect(facts, {
      'تاريخ المستند': '2026-12-20',
      'تاريخ الاستحقاق': '2027-01-20',
      'رقم الفاتورة الورقية': '55',
      'الشروط': 'الدفع نقدًا',
    });
  });
}
