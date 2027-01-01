/// One open document of a customer, as `field_operations.references` lists it.
class OutstandingDocument {
  OutstandingDocument({
    required this.voucherType,
    required this.voucherNo,
    required this.outstandingAmount,
    this.dueDate,
    this.paymentTerm,
  });

  final String voucherType;
  final String voucherNo;
  final num outstandingAmount;
  final String? dueDate;

  /// لو الفاتورة عليها جدول دفعات (Payment Schedule) بتخصيص حسب شرط الدفع،
  /// كل شرط بييجي كصف منفصل من `get_outstanding_reference_documents` — مش
  /// بنجمعهم في صف واحد زي الأول، لأن `Payment Entry` نفسه بيرفض يتسجل
  /// من غير `payment_term` محدد لكل صف مرجع لما يكون التخصيص مفعّل على
  /// الفاتورة (اتأكد حي: "لديه تخصيص بناءً على شرط الدفع ممكّن").
  final String? paymentTerm;

  /// مفتاح فريد حقيقي — `voucherNo` لوحده مش كفاية لما فاتورة واحدة ليها
  /// أكتر من شرط دفع.
  String get key => '$voucherNo|${paymentTerm ?? ''}';

  bool get isOverdue {
    final due = dueDate;
    if (due == null) return false;
    final parsed = DateTime.tryParse(due);
    if (parsed == null) return false;
    final today = DateTime.now();
    return parsed.isBefore(DateTime(today.year, today.month, today.day));
  }
}

int _piastres(num value) => (value * 100 + 1e-6).floor();

/// Spreads [amount] over the ticked documents in their given order (oldest
/// first). A ticked document the money does not reach stays with 0. Counted
/// in piastres, so the parts never add up to more than the amount.
Map<String, num> spreadReceipt(
  num amount,
  Iterable<OutstandingDocument> documents,
  Set<String> ticked,
) {
  var left = amount.isFinite && amount > 0 ? _piastres(amount) : 0;
  final result = <String, num>{};
  for (final document in documents) {
    if (!ticked.contains(document.key)) continue;
    final owed = document.outstandingAmount > 0
        ? _piastres(document.outstandingAmount)
        : 0;
    final part = left < owed ? left : owed;
    result[document.key] = part / 100;
    left -= part;
  }
  return result;
}

/// An invoice nobody approved yet, as `invoice_settlement.waiting` lists it.
/// It owes nothing in the books, so money for it is kept until it does.
class WaitingInvoice {
  const WaitingInvoice({
    required this.name,
    required this.total,
    required this.left,
    this.state,
  });

  static WaitingInvoice? of(Object? row) {
    if (row is! Map || row['name'] is! String || row['left'] is! num) {
      return null;
    }
    return WaitingInvoice(
      name: row['name'] as String,
      total: row['grand_total'] as num? ?? 0,
      left: row['left'] as num,
      state: row['workflow_state'] as String?,
    );
  }

  final String name;
  final num total;

  /// Still to be collected, after the money already kept for it.
  final num left;
  final String? state;
}

/// Writes the choice into the receipt: only shares above 0, since the server
/// refuses a 0, or the advance flag and no documents at all. Money for a
/// waiting invoice is such an advance too, with the invoice named on it.
void fillReceipt(
  Map<String, dynamic> payload, {
  required Iterable<OutstandingDocument> documents,
  required Map<String, num> shares,
  required bool advance,
  String? forInvoice,
}) {
  payload
    ..remove('references')
    ..remove('custom_keep_as_advance')
    ..remove('custom_for_invoice');
  if (advance || forInvoice != null) {
    payload['custom_keep_as_advance'] = 1;
    if (forInvoice != null) payload['custom_for_invoice'] = forInvoice;
    return;
  }
  payload['references'] = [
    for (final document in documents)
      if ((shares[document.key] ?? 0) > 0)
        {
          'reference_doctype': document.voucherType,
          'reference_name': document.voucherNo,
          'allocated_amount': shares[document.key],
          'payment_term': ?document.paymentTerm,
        },
  ];
}

/// The copy kept on the phone until the connection is back. By then another
/// receipt may have paid the same documents, and the server would refuse the
/// old shares. When everything was ticked it spreads the money itself, oldest
/// first, over what is owed on arrival, so the shares are left out.
Map<String, dynamic> receiptToQueue(
  Map<String, dynamic> payload, {
  required bool allTicked,
}) => {
  ...payload,
  if (allTicked && payload.containsKey('custom_mobile_receipt_key'))
    'references': const <Map<String, dynamic>>[],
};
