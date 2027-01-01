import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../utils/doc_status.dart';
import '../utils/activity_report.dart';
import '../utils/expense_export.dart';
import 'erp_service.dart';
import 'pdf_builder_service.dart';
import 'print_template_engine.dart';
import 'site_settings.dart';
import 'sync_status_service.dart';

/// Every PDF the app shares goes through here.
///
/// 1. Online, and the site offers a method for it: the server's finished
///    file, which carries the signatures and stamps.
/// 2. Otherwise the site's own print design, downloaded earlier, filled in
///    on the phone and stamped as unsigned.
/// 3. A site that never sent any design: a plain neutral layout.
///
/// A server refusal (403) is shown to the user and never worked around with
/// a local copy.
class PrintService {
  PrintService._();

  /// Turns a page into a PDF. Replaced in tests: it needs a real phone.
  @visibleForTesting
  static Future<Uint8List> Function(String html, {required bool landscape})
  convertHtml = _convertHtml;

  static Future<Uint8List> _convertHtml(
    String html, {
    required bool landscape,
  }) {
    const a4 = PdfPageFormat(
      21.0 * PdfPageFormat.cm,
      29.7 * PdfPageFormat.cm,
      marginAll: 0,
    );
    // The page already is complete HTML made for this converter; rebuilding
    // it with PDF widgets would mean writing the design in the app.
    // ignore: deprecated_member_use
    return Printing.convertHtml(
      html: html,
      format: landscape ? a4.landscape : a4,
    );
  }

  // ---- Documents ---------------------------------------------------

  /// [name] is null for a document still waiting in the queue.
  static Future<Uint8List> document({
    required String doctype,
    required String? name,
    required Map<String, dynamic> doc,
    Map<String, String> batchExpiry = const {},
  }) async {
    final bundle = await SiteSettings.instance.printBundle();
    if (name != null) {
      final file = await _fromServer(
        'document',
        // Or it comes in the language of the account that wrote it.
        {'doctype': doctype, 'name': name, 'lang': 'ar'},
        // A real refusal for a type the site does print; for the others the
        // refusal only means "no design for this type".
        drawAnyway: (e) => !(bundle?.documents.containsKey(doctype) ?? true),
      );
      if (file != null) return file;
    }
    final stamp = documentStamp(doc, sent: name != null);
    return _draw(
      fromDesign: bundle == null || !bundle.documents.containsKey(doctype)
          ? null
          : () => PrintTemplateEngine(bundle).document(
              doctype: doctype,
              doc: {...doc, 'name': name ?? '-'},
              stamp: stamp.text,
              stampNote: stamp.note,
              batchExpiry: batchExpiry,
            ),
      neutral: () => PdfBuilderService.buildDocumentPdf(
        doctype: doctype,
        name: name ?? '-',
        doc: doc,
        stamp: '${stamp.text} - ${stamp.note}',
      ),
    );
  }

  /// What a copy without signatures says about itself. It gives the state
  /// last known but never reads as an approval.
  static ({String text, String note}) documentStamp(
    Map<String, dynamic> doc, {
    required bool sent,
  }) {
    if (!sent) return (text: 'مسودة', note: 'لم تُرسل بعد، والأسعار تقديرية');
    final state = docStatusInfo(doc).label;
    if (doc['docstatus'] == 1) {
      return (text: 'نسخة غير معتمدة', note: 'آخر حالة معروفة: $state');
    }
    return (text: state, note: 'آخر حالة معروفة، بدون توقيعات');
  }

  // ---- Tables ------------------------------------------------------

  /// Customer statement. [loadRows] is only called when the phone has to
  /// draw it, since the server reads the whole period by itself.
  static Future<Uint8List> customerStatement({
    required String customer,
    required String customerLabel,
    required String company,
    required String start,
    required String end,
    required Future<StatementData> Function() loadRows,
  }) async {
    final file = await _fromServer('statement', {
      'customer': customer,
      if (company.isNotEmpty) 'company': company,
      'start': start,
      'end': end,
    });
    if (file != null) return file;
    final data = await loadRows();
    return _table(
      reportName: 'كشف حساب العميل',
      columns: [
        _column('date', 'التاريخ', 'Date'),
        _column('voucher_type', 'نوع المستند'),
        _column('voucher_no', 'رقم المستند'),
        _column('debit', 'مدين', 'Currency'),
        _column('credit', 'دائن', 'Currency'),
        _column('balance', 'الرصيد', 'Currency'),
      ],
      rows: [
        {
          'row_kind': 'opening',
          'voucher_type': 'رصيد أول المدة',
          'balance': data.opening,
        },
        for (final r in data.rows)
          {
            'date': r['date'],
            'voucher_type': r['voucherType'],
            'voucher_no': r['voucherNo'],
            'debit': r['debit'],
            'credit': r['credit'],
            'balance': r['balance'],
          },
        {
          'row_kind': 'total',
          'voucher_type': 'إجمالي الفترة',
          'debit': data.debit,
          'credit': data.credit,
        },
        {
          // The design reads the final balance as debit less credit.
          'row_kind': 'closing',
          'voucher_type': 'رصيد آخر المدة',
          'debit': data.closing > 0 ? data.closing : 0,
          'credit': data.closing < 0 ? -data.closing : 0,
          'balance': data.closing,
        },
      ],
      filters: {'customer': customerLabel, 'from_date': start, 'to_date': end},
      neutral: () => PdfBuilderService.buildCustomerStatementPdf(
        customerLabel: customerLabel,
        periodLabel: '$start - $end',
        opening: data.opening,
        debit: data.debit,
        credit: data.credit,
        currentBalance: data.closing,
        rows: data.rows,
      ),
    );
  }

  /// [serverFilters] is null when the server's report cannot show the same
  /// rows (more than one company, unknown company).
  static Future<Uint8List> stockMovement({
    required String warehouseLabel,
    required Map<String, dynamic>? serverFilters,
    required List<Map<String, dynamic>> rows,
  }) async {
    if (serverFilters != null) {
      final file = await _fromServer('report', {
        'report_name': 'Stock Ledger',
        'filters': jsonEncode(serverFilters),
      }, drawAnyway: (_) => true);
      if (file != null) return file;
    }
    String joined(Map<String, dynamic> r) => [
      r['batch'],
      r['serial'],
    ].where((v) => v?.toString().isNotEmpty ?? false).join(' / ');
    return _table(
      reportName: 'حركة المخزن',
      columns: [
        _column('date', 'التاريخ', 'Date'),
        _column('item_name', 'الصنف'),
        _column('warehouse', 'المخزن'),
        _column('voucher_type', 'نوع المستند'),
        _column('voucher_no', 'رقم المستند'),
        _column('batch_no', 'دفعة / سيريال'),
        _column('actual_qty', 'الحركة', 'Float'),
        _column('qty_after_transaction', 'الرصيد', 'Float'),
      ],
      rows: [
        for (final r in rows)
          {
            'date': r['date'],
            'item_name': r['item'],
            'warehouse': r['warehouse'],
            'voucher_type': r['voucherType'],
            'voucher_no': r['voucherNo'],
            'batch_no': joined(r),
            'actual_qty': r['qty'],
            'qty_after_transaction': r['balance'],
          },
      ],
      filters: {'warehouse': warehouseLabel},
      neutral: () => PdfBuilderService.buildStockStatementPdf(
        warehouseLabel: warehouseLabel,
        rows: rows,
      ),
    );
  }

  /// The rep's own list: it exists only in the app (it includes expenses not
  /// sent yet), so there is no server file to ask for.
  static Future<Uint8List> expenses({
    required String title,
    required String start,
    required String end,
    required List<ExpenseRow> rows,
  }) => _table(
    reportName: title,
    columns: [
      _column('date', 'التاريخ', 'Date'),
      _column('type', 'النوع'),
      _column('amount', 'المبلغ', 'Currency'),
      _column('status', 'الحالة'),
      _column('remarks', 'ملاحظات'),
    ],
    rows: [
      for (final r in rows)
        {
          'date': r.date,
          'type': r.vehicle == null ? r.type : '${r.type} (${r.vehicle})',
          'amount': r.amount,
          'status': r.status,
          'remarks': r.note,
        },
      {
        'is_total_row': 1,
        'amount': rows.fold<num>(0, (sum, r) => sum + r.amount),
      },
    ],
    filters: {'from_date': start, 'to_date': end},
    neutral: () => PdfBuilderService.buildExpensesPdf(
      title: title,
      periodLabel: '$start - $end',
      rows: rows,
    ),
  );

  /// The visits of a period in full or, without [visitsOnly], everything
  /// done in it; made in the app only.
  static Future<Uint8List> activity({
    required String title,
    required String start,
    required String end,
    required ActivityData data,
    bool visitsOnly = false,
  }) {
    final columns = visitsOnly ? visitColumns : activityColumns;
    final rows = visitsOnly ? visitTable(data) : activityTable(data);
    return _table(
      reportName: title,
      columns: [for (final c in columns.entries) _column(c.key, c.value)],
      rows: rows,
      filters: {'from_date': start, 'to_date': end},
      neutral: () => PdfBuilderService.buildTablePdf(
        title: title,
        periodLabel: '$start - $end',
        columns: columns,
        widths: visitsOnly
            ? const [1.9, 2.3, 2.3, 1.4, 1.3, 2, 2.3, 3.4]
            : const [2, 1.6, 1, 2.2, 2.6, 4, 1.6],
        rows: rows,
      ),
    );
  }

  static Map<String, dynamic> _column(
    String field,
    String label, [
    String type = 'Data',
  ]) => {'fieldname': field, 'label': label, 'fieldtype': type};

  static Future<Uint8List> _table({
    required String reportName,
    required List<Map<String, dynamic>> columns,
    required List<Map<String, dynamic>> rows,
    required Map<String, dynamic> filters,
    required Future<Uint8List> Function() neutral,
  }) async {
    final bundle = await SiteSettings.instance.printBundle();
    return _draw(
      landscape: true,
      fromDesign: bundle == null || bundle.reports.isEmpty
          ? null
          : () => PrintTemplateEngine(bundle).report(
              reportName: reportName,
              columns: columns,
              rows: rows,
              filters: filters,
              stamp: 'نسخة من التطبيق، بدون توقيعات',
            ),
      neutral: neutral,
    );
  }

  // ---- Shared ------------------------------------------------------

  /// The server's file, or null when the phone should draw it instead: no
  /// method on this site, no connection, or a refusal [drawAnyway] accepts.
  static Future<Uint8List?> _fromServer(
    String kind,
    Map<String, dynamic> params, {
    bool Function(ErpException e)? drawAnyway,
  }) async {
    await SiteSettings.instance.loadStored();
    final method = SiteSettings.instance.identity.printMethods[kind];
    if (method == null || !SyncStatusService().isOnline) return null;
    try {
      return await ErpService.callPdf(method, params: params);
    } on ErpException catch (e) {
      if (e.sessionExpired) rethrow;
      if (e.isConnectivityFailure) return null;
      if (e.statusCode == 403) rethrow;
      if (drawAnyway?.call(e) ?? false) return null;
      rethrow;
    }
  }

  static Future<Uint8List> _draw({
    required String Function()? fromDesign,
    required Future<Uint8List> Function() neutral,
    bool landscape = false,
  }) async {
    if (fromDesign != null) {
      try {
        return await convertHtml(fromDesign(), landscape: landscape);
      } catch (e) {
        // A design this version cannot run must not stop the rep's work.
        debugPrint('Print design failed, using the neutral layout: $e');
      }
    }
    return neutral();
  }
}

/// A loaded customer statement, ready to be drawn.
class StatementData {
  const StatementData({
    required this.opening,
    required this.debit,
    required this.credit,
    required this.closing,
    required this.rows,
  });

  final num opening, debit, credit, closing;
  final List<Map<String, dynamic>> rows;
}
