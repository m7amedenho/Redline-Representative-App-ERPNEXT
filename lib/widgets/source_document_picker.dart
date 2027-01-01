import 'dart:async';

import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/arabic_search.dart';
import '../utils/erp_error_handling.dart';
import '../utils/money.dart';
import 'loading_indicator.dart';
import 'search_picker.dart';

/// An approved order that still has something to invoice, or an issued
/// invoice whose goods come back. Only [customer]'s own when one is chosen.
Future<Map<String, dynamic>?> showSourceDocumentPicker(
  BuildContext context, {
  required bool order,
  PickedRecord? customer,
}) => Navigator.of(context).push<Map<String, dynamic>>(
  MaterialPageRoute(
    builder: (_) => _SourceDocumentPicker(order: order, customer: customer),
  ),
);

/// What is left to invoice of an order, or the whole of an invoice.
num sourceAmount(Map<String, dynamic> row) =>
    ((row['grand_total'] as num?) ?? 0) *
    (100 - ((row['per_billed'] as num?) ?? 0)) /
    100;

String sourceDate(Map<String, dynamic> row) =>
    '${row['transaction_date'] ?? row['posting_date'] ?? ''}';

const _paper = 'custom_رقم_الفاتورة_الورقية';

String? paperNumber(Map<String, dynamic> row) {
  final number = '${row[_paper] ?? ''}'.trim();
  return number.isEmpty ? null : number;
}

class _SourceDocumentPicker extends StatefulWidget {
  const _SourceDocumentPicker({required this.order, required this.customer});

  final bool order;
  final PickedRecord? customer;

  @override
  State<_SourceDocumentPicker> createState() => _SourceDocumentPickerState();
}

class _SourceDocumentPickerState extends State<_SourceDocumentPicker> {
  final _search = TextEditingController();
  Timer? _typing;
  List<Map<String, dynamic>>? _rows;
  String? _error;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final version = ++_version;
    final order = widget.order;
    final asked = _search.text.trim();
    final like = arabicLike(asked);
    try {
      final rows = await ErpService.getList(
        order ? 'Sales Order' : 'Sales Invoice',
        filters: [
          ['docstatus', '=', 1],
          if (order)
            ['billing_status', '!=', 'Fully Billed']
          else ...[
            ['is_return', '=', 0],
            // Old debts brought in from the books have no goods in them.
            ['is_opening', '!=', 'Yes'],
          ],
          if (widget.customer != null) ['customer', '=', widget.customer!.name],
        ],
        orFilters: asked.isEmpty
            ? null
            : [
                ['name', 'like', '%$asked%'],
                ['customer_name', 'like', like],
                if (!order) [_paper, 'like', '%$asked%'],
              ],
        fields: [
          'name',
          'customer',
          'customer_name',
          'grand_total',
          if (order) ...[
            'transaction_date',
            'per_billed',
          ] else ...[
            'posting_date',
            _paper,
          ],
        ],
        orderBy: order ? 'transaction_date desc' : 'posting_date desc',
        limit: 50,
      );
      if (!mounted || version != _version) return;
      setState(() {
        _rows = rows;
        _error = null;
      });
    } catch (e) {
      if (!mounted || version != _version) return;
      final message = e is ErpException && e.isConnectivityFailure
          ? 'يتطلب اختيار المستند اتصالًا بالخادم. يُرجى المحاولة عند عودة الاتصال.'
          : handleErpError(context, e);
      if (message != null) setState(() => _error = message);
    }
  }

  void _typed() {
    setState(() {});
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 350), _load);
  }

  @override
  Widget build(BuildContext context) {
    final customer = widget.customer;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: Text(
          widget.order ? 'اختيار الطلبية' : 'اختيار الفاتورة الأصلية',
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: TextField(
                controller: _search,
                onChanged: (_) => _typed(),
                decoration: InputDecoration(
                  hintText: customer != null
                      ? 'ابحث برقم المستند'
                      : 'ابحث باسم العميل أو برقم المستند',
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            if (customer != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.storefront_rounded,
                      size: 18,
                      color: AppColors.midGray,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'مستندات العميل: ${customer.label}',
                        style: const TextStyle(
                          color: AppColors.midGray,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final rows = _rows;
    if (_error != null || (rows != null && rows.isEmpty)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error ??
                    (widget.order
                        ? 'لا توجد طلبيات معتمدة بانتظار الفوترة'
                        : 'لا توجد فواتير معتمدة مطابقة'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _error == null ? AppColors.midGray : AppColors.danger,
                ),
              ),
              if (_error != null)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _error = null;
                      _rows = null;
                    });
                    _load();
                  },
                  child: const Text('إعادة المحاولة'),
                ),
            ],
          ),
        ),
      );
    }
    if (rows == null) return const LoadingIndicator();
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) => SourceDocumentCard(
        row: rows[i],
        order: widget.order,
        onTap: () => Navigator.of(context).pop(rows[i]),
      ),
    );
  }
}

/// One order or invoice: whose it is, its number and day, and its amount.
class SourceDocumentCard extends StatelessWidget {
  const SourceDocumentCard({
    super.key,
    required this.row,
    required this.order,
    this.onTap,
    this.footer,
  });

  final Map<String, dynamic> row;
  final bool order;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final paper = paperNumber(row);
    final date = sourceDate(row);
    final customer = '${row['customer_name'] ?? row['customer'] ?? ''}';
    return Material(
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        side: BorderSide(
          color: footer == null ? AppColors.line : AppColors.accentInk,
          width: footer == null ? 1 : 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.accent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      order
                          ? Icons.assignment_outlined
                          : Icons.receipt_long_outlined,
                      color: AppColors.accentInk,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          customer.isEmpty ? '${row['name']}' : customer,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (customer.isNotEmpty)
                          Text(
                            '${row['name']}',
                            style: const TextStyle(
                              color: AppColors.midGray,
                              fontSize: 12.5,
                            ),
                          ),
                        if (paper != null)
                          Text(
                            'الرقم الورقي: $paper',
                            style: const TextStyle(
                              color: AppColors.midGray,
                              fontSize: 12.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (date.isNotEmpty || row['grand_total'] != null) ...[
                const Divider(height: 22, color: AppColors.line),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        date,
                        style: const TextStyle(
                          color: AppColors.midGray,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (row['grand_total'] != null)
                      Text(
                        '${order ? 'المتبقي للفوترة' : 'الإجمالي'}: '
                        '${formatMoney(sourceAmount(row))} ج.م',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                ),
              ],
              ?footer,
            ],
          ),
        ),
      ),
    );
  }
}
