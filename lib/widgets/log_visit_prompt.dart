import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'attachment_field.dart';
import '../utils/attachment_draft.dart';
import '../local_db/sync_job_type.dart';
import '../services/erp_service.dart';
import '../services/location_capture_service.dart';
import '../services/sync_engine.dart';
import '../services/sync_status_service.dart';
import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/document_facts.dart';
import '../utils/money.dart';
import 'form_parts.dart';
import 'refusal_card.dart';
import 'search_picker.dart';
import 'visit_type_chips.dart';

/// بعد إرسال طلبية/فاتورة بنجاح — يسأل المندوب هل يسجل زيارة لنفس العميل،
/// ولو "نعم" ياخد ملاحظة اختيارية، يلتقط GPS best-effort (زي
/// [CustomerVisitsScreen])، وينشئ `Customer Visit` مربوطة بالمستند اللي
/// اتبعت (`reference_doctype`/`reference_name`). فشل تسجيل الزيارة نفسها
/// (لو حصل) ميرجعش المستند الأساسي أو يوقف تدفق الشاشة — هو إضافة، مش شرط.
Future<void> promptLogVisit(
  BuildContext context, {
  required String customer,
  String? territory,
  required String referenceDoctype,
  String? referenceName,
  required String visitType,
  String? receiptNumber,
}) async {
  final wantsToLog = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      title: const Text('تسجيل زيارة'),
      content: const Text('هل تريد تسجيل زيارة لهذا العميل؟'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('لا'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('نعم'),
        ),
      ],
    ),
  );
  if (wantsToLog != true || !context.mounted) return;

  // What the document itself says is always there, and ticked to begin with.
  final types = [
    for (final type in {visitType, ...await ErpService.visitTypes()})
      if (type != newCustomerVisit) type,
  ];
  if (!context.mounted) return;
  final attachments = AttachmentDraft();
  final entry = await showDialog<_VisitEntry>(
    context: context,
    builder: (context) => _VisitDialog(
      types: types,
      visitType: visitType,
      customer: customer,
      document: referenceName == null || referenceName.isEmpty
          ? null
          : (referenceDoctype, referenceName),
      receiptNumber: receiptNumber?.trim() ?? '',
      attachments: attachments,
    ),
  );
  if (entry == null) return attachments.dispose();
  final notes = entry.notes, receipt = entry.receipt;

  Map<String, dynamic>? visitBody;
  try {
    // What was written is not lost for a closed GPS: asked until it is on, or
    // until the rep gives the visit up.
    var location = await _captureVisitLocation();
    while (location == null) {
      if (!context.mounted || !await _showLocationRequired(context)) return;
      location = await _captureVisitLocation();
    }
    final salesPerson = await ErpService.resolveCurrentSalesPerson();
    visitBody = <String, dynamic>{
      'customer': customer,
      'visit_type': types.where(entry.types.contains).join('، '),
      if (territory != null && territory.isNotEmpty) 'territory': territory,
      'sales_person': ?salesPerson,
      if (notes.isNotEmpty) 'notes': notes,
      if (receipt.isNotEmpty) 'receipt_number': receipt,
      'location': location,
      if (entry.document case (final doctype, final name)) ...{
        'reference_doctype': doctype,
        'reference_name': name,
      },
    };
    final queued = !SyncStatusService().isOnline;
    var saved = 'تم حفظ الزيارة وستُرسل تلقائيًا عند عودة الاتصال';
    if (queued) {
      await attachments.handOver(
        (files) => SyncEngine().enqueue(
          type: SyncJobType.customerVisitCreate,
          payload: {...visitBody!, 'visit_datetime': visitTimeNow()},
          attachments: files,
        ),
      );
    } else {
      final created = await ErpService.createDoc('Customer Visit', visitBody);
      await attachments.attachTo('Customer Visit', created['name'] as String?);
      saved = visitSaved(created);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(saved)));
    }
  } on ErpException catch (e) {
    if (e.isConnectivityFailure && visitBody != null) {
      await attachments.handOver(
        (files) => SyncEngine().enqueue(
          type: SyncJobType.customerVisitCreate,
          payload: {...visitBody!, 'visit_datetime': visitTimeNow()},
          attachments: files,
        ),
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر الاتصال - تم حفظ الزيارة وستُرسل تلقائيًا'),
          ),
        );
      }
      return;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تسجيل الزيارة، لكن المستند حُفظ بنجاح'),
        ),
      );
      showServerRefusal(context, e);
    }
  } finally {
    attachments.dispose();
  }
}

/// Opens the settings that are missing. False when the rep turns back.
Future<bool> _showLocationRequired(BuildContext context) async {
  final serviceEnabled = await Geolocator.isLocationServiceEnabled();
  final permission = await Geolocator.checkPermission();
  if (!context.mounted) return false;
  final openSettings = await showRefusal(
    context,
    kind: Refusal.location,
    message:
        'لا يمكن تسجيل زيارة بدون الموقع. شغّل GPS وامنح التطبيق صلاحية الموقع ثم حاول مرة أخرى.',
    action: (
      serviceEnabled && permission != LocationPermission.deniedForever
          ? 'أعد المحاولة'
          : 'فتح الإعدادات',
      () {},
    ),
  );
  if (!openSettings) return false;
  if (!serviceEnabled) {
    await Geolocator.openLocationSettings();
  } else if (permission == LocationPermission.deniedForever) {
    await Geolocator.openAppSettings();
  }
  return true;
}

Future<String?> _captureVisitLocation() async {
  final result = await LocationCaptureService.capture();
  final position = result.position;
  if (position == null) return null;
  return jsonEncode({
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'properties': {},
        'geometry': {
          'type': 'Point',
          'coordinates': [position.longitude, position.latitude],
        },
      },
    ],
  });
}

typedef _VisitEntry = ({
  Set<String> types,
  String notes,
  String receipt,
  (String, String)? document,
});

class _VisitDialog extends StatefulWidget {
  const _VisitDialog({
    required this.types,
    required this.visitType,
    required this.customer,
    required this.document,
    required this.receiptNumber,
    required this.attachments,
  });

  final List<String> types;
  final String visitType, customer, receiptNumber;

  /// Doctype and name of what was just recorded; null while it still waits on
  /// the phone without a number.
  final (String, String)? document;
  final AttachmentDraft attachments;

  @override
  State<_VisitDialog> createState() => _VisitDialogState();
}

class _VisitDialogState extends State<_VisitDialog> {
  late Set<String> _chosen = {widget.visitType};
  late (String, String)? _document = widget.document;
  late final _receipt = TextEditingController(text: widget.receiptNumber);
  final _notes = TextEditingController();

  /// A receipt just recorded brings its own number.
  bool get _asksReceipt =>
      _chosen.contains('تحصيل') && widget.receiptNumber.isEmpty;

  bool get _ready =>
      _chosen.isNotEmpty && (!_asksReceipt || _receipt.text.trim().isNotEmpty);

  @override
  void dispose() {
    _receipt.dispose();
    _notes.dispose();
    super.dispose();
  }

  static String _label((String, String) document) =>
      '${documentTitle(document.$1)} ${document.$2}';

  Future<void> _pickDocument() async {
    final own = widget.document;
    final picked = await showSearchPicker(
      context: context,
      title: 'المستند المرتبط بالزيارة',
      hintText: 'ابحث برقم الفاتورة...',
      search: (query) async {
        final rows = await ErpService.getListSaved(
          'Sales Invoice',
          filters: [
            ['customer', '=', widget.customer],
            ['docstatus', '<', 2],
          ],
          fields: const ['name', 'posting_date', 'grand_total'],
          orderBy: 'posting_date desc, creation desc',
          limit: 50,
        );
        return [
          if (own != null && own.$2.contains(query.trim()))
            PickedRecord(
              name: own.$2,
              label: _label(own),
              subtitle: 'المستند الذي تم تسجيله الآن',
            ),
          for (final row in rows)
            if (row['name'] != own?.$2 &&
                '${row['name']}'.contains(query.trim()))
              PickedRecord(
                name: row['name'] as String,
                label: _label(('Sales Invoice', row['name'] as String)),
                subtitle:
                    '${row['posting_date'] ?? ''} • '
                    '${formatMoney((row['grand_total'] as num?) ?? 0)} ج.م',
              ),
        ];
      },
    );
    if (picked == null || !mounted) return;
    setState(
      () => _document = picked.name == own?.$2
          ? own
          : ('Sales Invoice', picked.name),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    title: const Text('تفاصيل الزيارة'),
    content: SizedBox(
      width: double.maxFinite,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'نوع الزيارة',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            const Text(
              'يمكن اختيار أكثر من نوع',
              style: TextStyle(color: AppColors.midGray, fontSize: 12),
            ),
            const SizedBox(height: 4),
            VisitTypeChips(
              types: widget.types,
              chosen: _chosen,
              onChanged: (now) => setState(() => _chosen = now),
            ),
            if (_asksReceipt) ...[
              const FieldLabel('رقم الإيصال الورقي'),
              TextField(
                controller: _receipt,
                decoration: const InputDecoration(
                  hintText: 'الرقم المكتوب على الإيصال',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
            const FieldLabel('المستند المرتبط'),
            PickerField(
              icon: Icons.link_rounded,
              hint: 'اختر فاتورة',
              value: _document == null ? null : _label(_document!),
              onTap: _pickDocument,
            ),
            const FieldLabel('ملاحظات'),
            TextField(
              controller: _notes,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'ما الذي تم في الزيارة؟',
              ),
            ),
            AttachmentField(draft: widget.attachments),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: !_ready
            ? null
            : () => Navigator.of(context).pop((
                types: _chosen,
                notes: _notes.text.trim(),
                receipt: _asksReceipt || _chosen.contains('تحصيل')
                    ? _receipt.text.trim()
                    : '',
                document: _document,
              )),
        child: const Text('حفظ'),
      ),
    ],
  );
}
