import 'html_text.dart';
import 'money.dart';

/// What the page of a document is called.
String documentTitle(String doctype) => switch (doctype) {
  'Sales Invoice' => 'فاتورة مبيعات',
  'Sales Order' => 'طلبية مبيعات',
  'Payment Entry' => 'سند تحصيل',
  'Customer' => 'بيانات العميل',
  'Customer Visit' => 'تفاصيل الزيارة',
  'Material Request' => 'طلب مواد',
  'Stock Entry' => 'حركة مخزون',
  'Expense Claim' => 'مصروف',
  'Vehicle Log' => 'سجل السيارة',
  'Issue' => 'مذكرة',
  'Staff Order' => 'أمر',
  _ => 'تفاصيل المستند',
};

/// What whoever approves a document must know of it, beside the customer, the
/// items and the totals that have their own places on the page.
List<(String, String)> documentFacts(Map<String, dynamic> doc) {
  String? text(Object? value) {
    final written = stripHtml('${value ?? ''}').trim();
    return written.isEmpty || written == 'No Remarks' ? null : written;
  }

  String? money(Object? value) =>
      value is num && value > 0 ? '${formatMoney(value)} ج.م' : null;
  final invoice = doc['doctype'] == 'Sales Invoice';
  final submitted = doc['docstatus'] == 1;
  final facts = <(String, String?)>[
    (
      'تاريخ المستند',
      text(doc['posting_date']) ?? text(doc['transaction_date']),
    ),
    if (invoice && doc['is_return'] != 1)
      ('تاريخ الاستحقاق', text(doc['due_date'])),
    (
      'رقم الفاتورة الورقية',
      invoice ? text(doc['custom_رقم_الفاتورة_الورقية']) : null,
    ),
    ('مرتجع عن الفاتورة', text(doc['return_against'])),
    ('خط السير', text(doc['territory'])),
    ('قائمة الأسعار', text(doc['selling_price_list'])),
    ('المخزن', text(doc['set_warehouse'])),
    ('الدفعات المقدمة المخصومة', money(doc['total_advance'])),
    if (invoice && submitted)
      ('المتبقي على العميل', money(doc['outstanding_amount'])),
    ('الشروط', text(doc['terms'])),
    ('ملاحظات', text(doc['remarks'])),
  ];
  return [
    for (final (label, value) in facts)
      if (value != null) (label, value),
  ];
}

/// What an expense was for and which treasury paid it. The amount has its own
/// place on the page.
List<(String, String)> expenseFacts(Map<String, dynamic> doc) {
  String? text(Object? value) {
    final written = stripHtml('${value ?? ''}').trim();
    return written.isEmpty ? null : written;
  }

  final rows = (doc['expenses'] as List? ?? const []).whereType<Map>();
  final types = {for (final row in rows) ?text(row['expense_type'])};
  final notes = {
    ?text(doc['remark']),
    for (final row in rows) ?text(row['description']),
  };
  return [
    if (types.isNotEmpty) ('نوع المصروف', types.join('، ')),
    ('البيان', notes.isEmpty ? 'لم يُكتب بيان' : notes.join(' - ')),
    if (text(doc['mode_of_payment']) case final treasury?)
      ('صُرف من خزنة', treasury),
  ];
}

/// When the money of a document is due. An invoice without a schedule of its
/// own is due in full on its one date.
List<Map<String, dynamic>> dueDatesOf(Map<String, dynamic> doc) {
  final schedule = doc['payment_schedule'];
  if (schedule is List && schedule.isNotEmpty) {
    return [
      for (final row in schedule.whereType<Map>())
        Map<String, dynamic>.from(row),
    ];
  }
  if (doc['doctype'] != 'Sales Invoice' ||
      doc['is_return'] == 1 ||
      doc['due_date'] == null) {
    return const [];
  }
  return [
    {
      'due_date': doc['due_date'],
      'outstanding': doc['docstatus'] == 1
          ? doc['outstanding_amount']
          : doc['grand_total'],
    },
  ];
}
