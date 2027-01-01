import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../utils/expense_export.dart';
import 'site_settings.dart';

const _docTypeTitles = {
  'Sales Invoice': 'فاتورة مبيعات',
  'Sales Order': 'طلبية مبيعات',
  'Customer': 'بيانات عميل',
  'Payment Entry': 'إيصال استلام',
};

/// The neutral layout: used only on a site that never sent its own print
/// designs (see `PrintService`), so it holds no company's look. Needs no
/// network at all; the font is bundled with the app.
///
/// IMPORTANT: `pw.Document(theme: ...)` only supplies the font for text
/// that carries NO explicit [pw.TextStyle] at all — any `pw.TextStyle(...)`
/// that doesn't itself set `font:` silently falls back to the `pdf`
/// package's built-in base font, which has no Arabic glyphs. So every
/// [pw.TextStyle] below explicitly passes `regularFont` or `boldFont` —
/// never a bare/`const` style.
class PdfBuilderService {
  static Future<Uint8List> buildDocumentPdf({
    required String doctype,
    required String name,
    required Map<String, dynamic> doc,
    String? stamp,
  }) async {
    final regularFont = await _loadFont('assets/fonts/Cairo-Regular.ttf');
    final boldFont = await _loadFont('assets/fonts/Cairo-Bold.ttf');

    final pdfDoc = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );

    final title = _docTypeTitles[doctype] ?? doctype;
    final company = (doc['company'] as String?) ?? '';
    final partyName =
        (doc['customer_name'] ??
                doc['customer'] ??
                doc['party_name'] ??
                doc['party'] ??
                doc['customer_group'])
            ?.toString();
    final partyCode = (doc['customer'] ?? doc['party'])?.toString();
    final date =
        (doc['posting_date'] ?? doc['transaction_date'] ?? doc['creation'])
            ?.toString()
            .split(' ')
            .first;

    final items = doc['items'];
    final itemRows = items is List
        ? items
              .whereType<Map>()
              .map((i) => Map<String, dynamic>.from(i))
              .toList()
        : <Map<String, dynamic>>[];

    pdfDoc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            ..._identityHeader(regularFont, boldFont),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  name,
                  style: pw.TextStyle(font: boldFont, fontSize: 11),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      title,
                      style: pw.TextStyle(font: boldFont, fontSize: 18),
                    ),
                    if (company.isNotEmpty)
                      pw.Text(
                        company,
                        style: pw.TextStyle(font: regularFont, fontSize: 11),
                      ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Divider(thickness: 1),
          ],
        ),
        footer: (context) => pw.Column(
          children: [
            pw.Divider(thickness: 0.5),
            pw.Text(
              'صفحة ${context.pageNumber} من ${context.pagesCount}',
              style: pw.TextStyle(
                font: regularFont,
                fontSize: 9,
                color: PdfColors.grey600,
              ),
            ),
          ],
        ),
        build: (context) => [
          if (stamp != null)
            pw.Container(
              margin: const pw.EdgeInsets.only(top: 6),
              padding: const pw.EdgeInsets.all(6),
              alignment: pw.Alignment.center,
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.orange800, width: 1.5),
              ),
              child: pw.Text(
                stamp,
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: 13,
                  color: PdfColors.orange800,
                ),
              ),
            ),
          pw.SizedBox(height: 8),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              if (date != null)
                _labelValue(regularFont, boldFont, 'التاريخ', date),
              if (partyName != null)
                _labelValue(regularFont, boldFont, 'العميل', partyName),
              if (partyCode != null && partyCode != partyName)
                _labelValue(regularFont, boldFont, 'كود العميل', partyCode),
            ],
          ),
          pw.SizedBox(height: 18),
          if (itemRows.isNotEmpty) _itemsTable(regularFont, boldFont, itemRows),
          pw.SizedBox(height: 12),
          pw.Align(
            alignment: pw.Alignment.centerLeft,
            child: _totalsBlock(regularFont, boldFont, doc),
          ),
          if ((doc['terms'] as String?)?.trim().isNotEmpty ?? false) ...[
            pw.SizedBox(height: 18),
            pw.Text(
              'الشروط والأحكام',
              style: pw.TextStyle(font: boldFont, fontSize: 11),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              (doc['terms'] as String)
                  .replaceAll(RegExp(r'<[^>]*>'), '')
                  .trim(),
              style: pw.TextStyle(font: regularFont, fontSize: 9.5),
            ),
          ],
        ],
      ),
    );

    return pdfDoc.save();
  }

  /// Customer account statement — same on-device generation approach, built
  /// from the same rows already computed/shown on
  /// `CustomerStatementScreen` (each with `date`/`voucherType`/`voucherNo`/
  /// `debit`/`credit`/`balance`), so the exported PDF always matches
  /// exactly what the rep is looking at on screen.
  static Future<Uint8List> buildCustomerStatementPdf({
    required String customerLabel,
    required List<Map<String, dynamic>> rows,
    required num currentBalance,
    String? periodLabel,
    num opening = 0,
    num debit = 0,
    num credit = 0,
  }) async {
    final regularFont = await _loadFont('assets/fonts/Cairo-Regular.ttf');
    final boldFont = await _loadFont('assets/fonts/Cairo-Bold.ttf');

    final pdfDoc = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );

    final headerStyle = pw.TextStyle(
      font: boldFont,
      fontSize: 10,
      color: PdfColors.white,
    );
    final cellStyle = pw.TextStyle(font: regularFont, fontSize: 9.5);

    pdfDoc.addPage(
      pw.MultiPage(
        maxPages: 2000,
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            ..._identityHeader(regularFont, boldFont),
            pw.Text(
              'كشف حساب — $customerLabel',
              style: pw.TextStyle(font: boldFont, fontSize: 16),
            ),
            if (periodLabel != null)
              pw.Text(
                '$periodLabel  أول المدة ${_fmt(opening)}  مدين ${_fmt(debit)}  دائن ${_fmt(credit)}',
                style: pw.TextStyle(font: regularFont, fontSize: 9),
              ),
            pw.SizedBox(height: 6),
            pw.Divider(thickness: 1),
          ],
        ),
        footer: (context) => pw.Column(
          children: [
            pw.Divider(thickness: 0.5),
            pw.Text(
              'صفحة ${context.pageNumber} من ${context.pagesCount}',
              style: pw.TextStyle(
                font: regularFont,
                fontSize: 9,
                color: PdfColors.grey600,
              ),
            ),
          ],
        ),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'رصيد آخر المدة',
                  style: pw.TextStyle(font: regularFont, fontSize: 10),
                ),
                pw.Text(
                  '${_fmt(currentBalance)} ج.م',
                  style: pw.TextStyle(font: boldFont, fontSize: 13),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            columnWidths: const {
              0: pw.FlexColumnWidth(2),
              1: pw.FlexColumnWidth(3),
              2: pw.FlexColumnWidth(1.5),
              3: pw.FlexColumnWidth(1.5),
              4: pw.FlexColumnWidth(1.7),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: _headColor),
                children: [
                  _cell('الرصيد', headerStyle, pad: 6),
                  _cell('دائن', headerStyle, pad: 6),
                  _cell('مدين', headerStyle, pad: 6),
                  _cell('المستند', headerStyle, pad: 6),
                  _cell('التاريخ', headerStyle, pad: 6),
                ],
              ),
              ...rows.map((row) {
                final voucherType = (row['voucherType'] as String?) ?? '';
                final voucherNo = (row['voucherNo'] as String?) ?? '';
                final debit = (row['debit'] as num?) ?? 0;
                final credit = (row['credit'] as num?) ?? 0;
                final balance = (row['balance'] as num?) ?? 0;
                final date = (row['date'] as String?) ?? '';
                return pw.TableRow(
                  children: [
                    _cell(_fmt(balance), cellStyle, pad: 6),
                    _cell(credit > 0 ? _fmt(credit) : '—', cellStyle, pad: 6),
                    _cell(debit > 0 ? _fmt(debit) : '—', cellStyle, pad: 6),
                    _cell(
                      voucherType.isEmpty ? '—' : '$voucherType $voucherNo',
                      cellStyle,
                      pad: 6,
                    ),
                    _cell(date, cellStyle, pad: 6),
                  ],
                );
              }),
            ],
          ),
        ],
      ),
    );

    return pdfDoc.save();
  }

  /// Any plain table, landscape, in the reading order of [columns].
  static Future<Uint8List> buildTablePdf({
    required String title,
    required String periodLabel,
    required Map<String, String> columns,
    required List<double> widths,
    required List<Map<String, String>> rows,
  }) async {
    final regular = await _loadFont('assets/fonts/Cairo-Regular.ttf');
    final bold = await _loadFont('assets/fonts/Cairo-Bold.ttf');
    final pdfDoc = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );
    final head = pw.TextStyle(
      font: bold,
      fontSize: 9.5,
      color: PdfColors.white,
    );
    final cell = pw.TextStyle(font: regular, fontSize: 9);
    // The first column belongs on the right.
    final keys = columns.keys.toList().reversed.toList();
    pdfDoc.addPage(
      pw.MultiPage(
        maxPages: 500,
        pageFormat: PdfPageFormat.a4.landscape,
        textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(24),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            ..._identityHeader(regular, bold),
            pw.Text(title, style: pw.TextStyle(font: bold, fontSize: 15)),
            pw.Text(periodLabel, style: cell),
            pw.Divider(thickness: 1),
          ],
        ),
        footer: (context) => pw.Text(
          'صفحة ${context.pageNumber} من ${context.pagesCount}',
          style: cell,
        ),
        build: (context) => [
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            columnWidths: {
              for (final (i, w) in widths.reversed.indexed)
                i: pw.FlexColumnWidth(w),
            },
            children: [
              pw.TableRow(
                repeat: true,
                decoration: pw.BoxDecoration(color: _headColor),
                children: [for (final k in keys) _cell(columns[k]!, head)],
              ),
              for (final row in rows)
                pw.TableRow(
                  decoration: row.containsKey('row_kind')
                      ? const pw.BoxDecoration(color: PdfColors.grey200)
                      : null,
                  children: [
                    for (final k in keys)
                      _cell(
                        row[k] ?? '',
                        row.containsKey('row_kind')
                            ? cell.copyWith(font: bold)
                            : cell,
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
    return pdfDoc.save();
  }

  /// "My expenses" report for a date range.
  static Future<Uint8List> buildExpensesPdf({
    required String title,
    required String periodLabel,
    required List<ExpenseRow> rows,
  }) async {
    final regularFont = await _loadFont('assets/fonts/Cairo-Regular.ttf');
    final boldFont = await _loadFont('assets/fonts/Cairo-Bold.ttf');
    final pdfDoc = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );
    final headerStyle = pw.TextStyle(
      font: boldFont,
      fontSize: 10,
      color: PdfColors.white,
    );
    final cellStyle = pw.TextStyle(font: regularFont, fontSize: 9.5);
    final total = rows.fold<num>(0, (s, r) => s + r.amount);

    pdfDoc.addPage(
      pw.MultiPage(
        maxPages: 500,
        pageFormat: PdfPageFormat.a4,
        textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            ..._identityHeader(regularFont, boldFont),
            pw.Text(title, style: pw.TextStyle(font: boldFont, fontSize: 16)),
            pw.Text(
              periodLabel,
              style: pw.TextStyle(font: regularFont, fontSize: 9),
            ),
            pw.SizedBox(height: 6),
            pw.Divider(thickness: 1),
          ],
        ),
        footer: (context) => pw.Text(
          'صفحة ${context.pageNumber} من ${context.pagesCount}',
          style: pw.TextStyle(
            font: regularFont,
            fontSize: 9,
            color: PdfColors.grey600,
          ),
        ),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'إجمالي المصروفات (${rows.length})',
                  style: pw.TextStyle(font: regularFont, fontSize: 10),
                ),
                pw.Text(
                  '${_fmt(total)} ج.م',
                  style: pw.TextStyle(font: boldFont, fontSize: 13),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            columnWidths: const {
              0: pw.FlexColumnWidth(3),
              1: pw.FlexColumnWidth(1.3),
              2: pw.FlexColumnWidth(1.6),
              3: pw.FlexColumnWidth(2.2),
              4: pw.FlexColumnWidth(1.7),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: _headColor),
                children: [
                  _cell('ملاحظات', headerStyle, pad: 6),
                  _cell('الحالة', headerStyle, pad: 6),
                  _cell('المبلغ', headerStyle, pad: 6),
                  _cell('النوع', headerStyle, pad: 6),
                  _cell('التاريخ', headerStyle, pad: 6),
                ],
              ),
              ...rows.map(
                (r) => pw.TableRow(
                  children: [
                    _cell(
                      (r.note == null || r.note!.isEmpty) ? '—' : r.note!,
                      cellStyle,
                      pad: 6,
                    ),
                    _cell(r.status, cellStyle, pad: 6),
                    _cell(_fmt(r.amount), cellStyle, pad: 6),
                    _cell(
                      r.vehicle == null ? r.type : '${r.type} (${r.vehicle})',
                      cellStyle,
                      pad: 6,
                    ),
                    _cell(r.date, cellStyle, pad: 6),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return pdfDoc.save();
  }

  static Future<Uint8List> buildStockStatementPdf({
    required String warehouseLabel,
    required List<Map<String, dynamic>> rows,
  }) async {
    final regularFont = await _loadFont('assets/fonts/Cairo-Regular.ttf');
    final boldFont = await _loadFont('assets/fonts/Cairo-Bold.ttf');
    final pdfDoc = pw.Document(
      theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
    );
    final headerStyle = pw.TextStyle(
      font: boldFont,
      fontSize: 8.5,
      color: PdfColors.white,
    );
    final cellStyle = pw.TextStyle(font: regularFont, fontSize: 7.5);
    pdfDoc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        textDirection: pw.TextDirection.rtl,
        margin: const pw.EdgeInsets.all(24),
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            ..._identityHeader(regularFont, boldFont),
            pw.Text(
              'كشف حركة المخزن — $warehouseLabel',
              style: pw.TextStyle(font: boldFont, fontSize: 16),
            ),
            pw.SizedBox(height: 6),
            pw.Divider(),
          ],
        ),
        footer: (context) => pw.Text(
          'صفحة ${context.pageNumber} من ${context.pagesCount}',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(font: regularFont, fontSize: 8),
        ),
        build: (_) => [
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300, width: .5),
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: _headColor),
                children: [
                  for (final label in const [
                    'الرصيد',
                    'الحركة',
                    'دفعة / سيريال',
                    'المستند',
                    'المخزن',
                    'الصنف',
                    'التاريخ',
                  ])
                    _cell(label, headerStyle, pad: 5),
                ],
              ),
              ...rows.map(
                (row) => pw.TableRow(
                  children: [
                    _cell(_fmt(row['balance']), cellStyle),
                    _cell(_fmt(row['qty']), cellStyle),
                    _cell(
                      [row['batch'], row['serial']]
                          .where(
                            (value) => value?.toString().isNotEmpty ?? false,
                          )
                          .join(' / '),
                      cellStyle,
                    ),
                    _cell(
                      '${row['voucherType'] ?? ''} ${row['voucherNo'] ?? ''}',
                      cellStyle,
                    ),
                    _cell(row['warehouse']?.toString() ?? '', cellStyle),
                    _cell(row['item']?.toString() ?? '', cellStyle),
                    _cell(row['date']?.toString() ?? '', cellStyle),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return pdfDoc.save();
  }

  static PdfColor get _headColor {
    final color = SiteSettings.instance.identity.primaryColor;
    return color == null
        ? PdfColors.grey800
        : PdfColor.fromInt(color.toARGB32());
  }

  /// The stored company identity, or nothing at all when the site has none.
  static List<pw.Widget> _identityHeader(pw.Font regular, pw.Font bold) {
    final identity = SiteSettings.instance.identity;
    final logo = identity.logo;
    if (logo == null && identity.companyName.isEmpty) return const [];
    pw.Widget? image;
    if (logo != null) {
      try {
        image = pw.Image(pw.MemoryImage(logo), height: 46);
      } catch (_) {
        // An image format the PDF writer cannot read: print without it.
      }
    }
    return [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          ?image,
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                identity.companyName,
                style: pw.TextStyle(font: bold, fontSize: 13),
              ),
              if (identity.tagline.isNotEmpty)
                pw.Text(
                  identity.tagline,
                  style: pw.TextStyle(font: regular, fontSize: 9),
                ),
              if (identity.phone.isNotEmpty)
                pw.Text(
                  identity.phone,
                  style: pw.TextStyle(font: regular, fontSize: 9),
                ),
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 8),
    ];
  }

  static pw.Widget _labelValue(
    pw.Font regularFont,
    pw.Font boldFont,
    String label,
    String value,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            font: regularFont,
            fontSize: 9,
            color: PdfColors.grey600,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(value, style: pw.TextStyle(font: boldFont, fontSize: 11)),
      ],
    );
  }

  static pw.Widget _itemsTable(
    pw.Font regularFont,
    pw.Font boldFont,
    List<Map<String, dynamic>> rows,
  ) {
    final headerStyle = pw.TextStyle(
      font: boldFont,
      fontSize: 10,
      color: PdfColors.white,
    );
    final cellStyle = pw.TextStyle(font: regularFont, fontSize: 9.5);

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(4),
        1: pw.FlexColumnWidth(1.3),
        2: pw.FlexColumnWidth(1.6),
        3: pw.FlexColumnWidth(1.8),
      },
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: _headColor),
          children: [
            _cell('الإجمالي', headerStyle, pad: 6),
            _cell('السعر', headerStyle, pad: 6),
            _cell('الكمية', headerStyle, pad: 6),
            _cell('الصنف', headerStyle, pad: 6),
          ],
        ),
        ...rows.map((item) {
          final baseName = (item['item_name'] ?? item['item_code'] ?? '—')
              .toString();
          final tracking = <String>[
            if ((item['batch_details']?.toString().trim().isNotEmpty ?? false))
              'دفعة: ${item['batch_details']}'
            else if ((item['batch_no']?.toString().trim().isNotEmpty ?? false))
              'دفعة: ${item['batch_no']}',
            if ((item['serial_details']?.toString().trim().isNotEmpty ?? false))
              'سيريال: ${item['serial_details']}'
            else if ((item['serial_no']?.toString().trim().isNotEmpty ?? false))
              'سيريال: ${item['serial_no'].toString().replaceAll('\n', '، ')}',
          ];
          final itemName = tracking.isEmpty
              ? baseName
              : '$baseName\n${tracking.join(' • ')}';
          final qty = item['qty'];
          final rate = item['rate'];
          final amount = item['amount'];
          return pw.TableRow(
            children: [
              _cell(_fmt(amount), cellStyle, pad: 6),
              _cell(_fmt(rate), cellStyle, pad: 6),
              _cell(_fmt(qty), cellStyle, pad: 6),
              _cell(itemName, cellStyle, pad: 6),
            ],
          );
        }),
      ],
    );
  }

  static pw.Widget _cell(String text, pw.TextStyle style, {double pad = 4}) {
    return pw.Padding(
      padding: pw.EdgeInsets.all(pad),
      child: pw.Text(text, style: style, textAlign: pw.TextAlign.right),
    );
  }

  static pw.Widget _totalsBlock(
    pw.Font regularFont,
    pw.Font boldFont,
    Map<String, dynamic> doc,
  ) {
    final netTotal = doc['net_total'];
    final discountAmount = doc['discount_amount'];
    final discountPercent = doc['additional_discount_percentage'];
    final grandTotal = doc['grand_total'];
    final outstanding = doc['outstanding_amount'];
    final paidAmount = doc['paid_amount'];

    final rows = <pw.Widget>[];
    void addRow(String label, dynamic value, {bool bold = false}) {
      if (value == null) return;
      final font = bold ? boldFont : regularFont;
      rows.add(
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                _fmt(value),
                style: pw.TextStyle(font: font, fontSize: bold ? 12 : 10),
              ),
              pw.Text(
                label,
                style: pw.TextStyle(
                  font: font,
                  fontSize: bold ? 12 : 10,
                  color: bold ? null : PdfColors.grey700,
                ),
              ),
            ],
          ),
        ),
      );
    }

    addRow('الصافي', netTotal);
    if (discountAmount is num && discountAmount > 0) {
      addRow(
        (discountPercent is num && discountPercent > 0)
            ? 'الخصم ($discountPercent%)'
            : 'الخصم',
        discountAmount,
      );
    }
    addRow('الإجمالي النهائي', grandTotal, bold: true);
    if (paidAmount != null) addRow('المدفوع', paidAmount);
    if (outstanding is num && outstanding > 0) addRow('المتبقي', outstanding);

    return pw.Container(
      width: 220,
      alignment: pw.Alignment.centerRight,
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  static Future<pw.Font> _loadFont(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return pw.Font.ttf(data);
  }

  static String _fmt(dynamic value) {
    if (value == null) return '—';
    if (value is num) return value.toStringAsFixed(2);
    return value.toString();
  }
}
