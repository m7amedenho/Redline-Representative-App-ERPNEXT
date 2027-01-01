import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/money.dart';
import 'visit_map.dart';

/// [latitude, longitude] of an ERPNext Geolocation value, or null.
List<double>? visitPoint(Object? location) {
  try {
    final value = location is String ? jsonDecode(location) : location;
    for (final feature in (value as Map)['features'] as List) {
      final geometry = (feature as Map)['geometry'] as Map;
      if (geometry['type'] != 'Point') continue;
      final at = geometry['coordinates'] as List;
      final lng = (at[0] as num).toDouble(), lat = (at[1] as num).toDouble();
      if (lat.abs() <= 90 && lng.abs() <= 180) return [lat, lng];
    }
  } catch (_) {
    // Not a location: the page says there is none.
  }
  return null;
}

/// A visit in full, on the page its notice opens. What the document itself
/// holds shows at once; receipts and the customer's details follow from
/// red_app.mobile_visit.
class VisitDetails extends StatefulWidget {
  const VisitDetails({super.key, required this.doc});

  final Map<String, dynamic> doc;

  @override
  State<VisitDetails> createState() => _VisitDetailsState();
}

class _VisitDetailsState extends State<VisitDetails> {
  Map<String, dynamic>? _more;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(VisitDetails old) {
    super.didUpdateWidget(old);
    // The page was pulled to refresh.
    if (!identical(old.doc, widget.doc)) _load();
  }

  Future<void> _load() async {
    final name = widget.doc['name'] as String;
    try {
      final result = await CacheService.getListCached(
        cacheDoctype: 'VisitDetails',
        cacheKey: name,
        fetch: () async => [
          await ErpService.callMethod(
            '/api/method/red_app.mobile_visit.details',
            params: {'name': name},
          ),
        ],
      );
      if (mounted) {
        setState(() {
          _more = result.rows.first;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _retry() {
    setState(() => _failed = false);
    _load();
  }

  @override
  Widget build(BuildContext context) => VisitDetailsView(
    doc: widget.doc,
    more: _more,
    onRetry: _failed && _more == null ? _retry : null,
  );
}

class VisitDetailsView extends StatelessWidget {
  const VisitDetailsView({
    super.key,
    required this.doc,
    this.more,
    this.onRetry,
    this.showTiles = true,
  });

  final Map<String, dynamic> doc;

  /// null while loading, or after a failure when [onRetry] is set.
  final Map<String, dynamic>? more;
  final VoidCallback? onRetry;
  final bool showTiles;

  static List<Map<String, dynamic>> _rows(Object? value) =>
      (value as List? ?? const []).cast<Map<String, dynamic>>();

  Future<void> _open(BuildContext context, Uri uri) async {
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Reported below.
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر الفتح على هذا الجهاز.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final more = this.more;
    final customer = doc['customer'] as String? ?? '';
    final label =
        more?['customer_name'] as String? ??
        doc['customer_name'] as String? ??
        customer;
    final point = visitPoint(doc['location']);
    final phones = (more?['phones'] as List? ?? const []).cast<String>();
    final receipts = _rows(more?['receipts']);
    final others = _rows(more?['other_receipts']);
    // The first one alone, from a server before the visits were joined.
    final sales = more?['sales'] == null
        ? [?more?['sale'] as Map<String, dynamic>?]
        : _rows(more!['sales']);
    final times = timesOf(doc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card([
          _line(customer.isEmpty ? 'عميل جديد (غير مسجل)' : 'العميل', label),
          _line('المندوب', doc['sales_person']),
          _line('نوع الزيارة', doc['visit_type']),
          _line(
            times.isEmpty ? 'الوقت' : 'أول زيارة',
            '${dayOf(doc['visit_datetime'])}  ${timeOf(doc['visit_datetime'])}',
          ),
          if (more != null)
            _line('ترتيبها في يوم المندوب', 'الزيارة رقم ${more['number']}'),
          _line('قادم من', more?['came_from']),
          _line('خط السير', doc['territory']),
          if (times.isEmpty) _line('رقم الوصل', doc['receipt_number']),
          if (times.isEmpty) _line('ملاحظات', doc['notes']),
          _line('العنوان', more?['address']),
          for (final phone in phones)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () =>
                    _open(context, Uri(scheme: 'tel', path: phone)),
                icon: const Icon(Icons.phone_rounded, size: 18),
                label: Text(phone, textDirection: TextDirection.ltr),
              ),
            ),
          if (customer.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => context.push(
                  '/customer-statement/${Uri.encodeComponent(customer)}'
                  '?label=${Uri.encodeComponent(label)}',
                ),
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text('كشف حساب العميل'),
              ),
            ),
        ]),
        if (times.isNotEmpty)
          _card([
            _title('زيارات هذا اليوم (${times.length})'),
            for (final (i, time) in times.indexed) ...[
              if (i > 0) const Divider(height: 18),
              Text(
                '${timeOf(time['visit_datetime'])} · ${time['visit_type']}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
              _line('رقم الوصل', time['receipt_number']),
              _line('ملاحظات', time['notes']),
            ],
          ]),
        if (onRetry != null)
          _card([
            const Text(
              'تعذر تحميل التحصيل وبيانات العميل.',
              style: TextStyle(color: AppColors.danger),
            ),
            TextButton(onPressed: onRetry, child: const Text('حاول مرة أخرى')),
          ])
        else if (more == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          if (customer.isNotEmpty)
            _card([
              _title('التحصيل'),
              if (receipts.isEmpty)
                const Text(
                  'لا يوجد تحصيل مسجل مع هذه الزيارة',
                  style: TextStyle(color: AppColors.midGray, fontSize: 13),
                ),
              for (final r in receipts) _document(context, r),
            ]),
          if (others.isNotEmpty)
            _card([
              _title('تحصيلات أخرى من العميل في نفس اليوم'),
              for (final r in others) _document(context, r),
            ]),
          for (final sale in sales)
            _card([
              _title(
                sale['doctype'] == 'Sales Order'
                    ? 'الطلبية المرتبطة'
                    : 'الفاتورة المرتبطة',
              ),
              _document(context, sale),
            ]),
        ],
        _card([
          _title('موقع الزيارة'),
          if (point == null)
            const Text(
              'لا يوجد موقع مسجل لهذه الزيارة',
              style: TextStyle(color: AppColors.midGray, fontSize: 13),
            )
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                height: 220,
                child: VisitMap(
                  interactive: false,
                  showTiles: showTiles,
                  data: ActivityData({
                    // One pin on its own needs no number.
                    'from_date': '',
                    'to_date': null,
                    'visits': [
                      {...doc, 'point': point},
                    ],
                  }),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _open(
                context,
                Uri.https('www.google.com', '/maps/search/', {
                  'api': '1',
                  'query': '${point[0]},${point[1]}',
                }),
              ),
              icon: const Icon(Icons.map_outlined, size: 18),
              label: const Text('افتح الموقع في خرائط جوجل'),
            ),
          ],
        ]),
      ],
    );
  }

  Widget _document(BuildContext context, Map<String, dynamic> row) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _line(
        'المبلغ',
        '${formatMoney(row['amount'] as num)} ${more?['currency']}',
      ),
      _line('طريقة الدفع', row['mode']),
      _line('رقم الوصل', row['paper']),
      _line('التاريخ', row['date']),
      _line('الحالة', row['state']),
      _line('ملاحظات', row['remarks']),
      if (row['can_open'] == true)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () => context.push(
              '/document/${Uri.encodeComponent(row['doctype'] as String)}'
              '/${Uri.encodeComponent(row['name'] as String)}',
            ),
            child: Text('افتح ${row['name']}'),
          ),
        )
      else
        _line('المستند', row['name']),
      const SizedBox(height: 6),
    ],
  );

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
    ),
  );

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _line(String label, Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(color: AppColors.midGray),
            ),
            TextSpan(
              text: text,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 13.5),
      ),
    );
  }
}
