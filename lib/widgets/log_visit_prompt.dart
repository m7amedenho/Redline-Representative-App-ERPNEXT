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
import 'refusal_card.dart';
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
  String visitType = 'متابعة',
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

  // What the document itself says is always there; a receipt needs its own.
  final types = [
    for (final type in {visitType, ...await ErpService.visitTypes()})
      if (type == visitType || type != newCustomerVisit && type != 'تحصيل')
        type,
  ];
  var chosen = {visitType};
  if (!context.mounted) return;
  final notesController = TextEditingController();
  final attachments = AttachmentDraft();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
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
              if (types.length > 1) ...[
                const Text(
                  'نوع الزيارة',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                StatefulBuilder(
                  builder: (_, redraw) => VisitTypeChips(
                    types: types,
                    chosen: chosen,
                    onChanged: (now) =>
                        redraw(() => chosen = {...now, visitType}),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'ملاحظات (اختياري)...',
                ),
              ),
              AttachmentField(draft: attachments),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('حفظ'),
        ),
      ],
    ),
  );
  final notes = notesController.text.trim();
  notesController.dispose();
  if (confirmed != true) return attachments.dispose();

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
      'visit_type': types.where(chosen.contains).join('، '),
      if (territory != null && territory.isNotEmpty) 'territory': territory,
      'sales_person': ?salesPerson,
      if (notes.isNotEmpty) 'notes': notes,
      if (receiptNumber != null && receiptNumber.trim().isNotEmpty)
        'receipt_number': receiptNumber.trim(),
      'location': location,
      if (referenceName != null && referenceName.isNotEmpty) ...{
        'reference_doctype': referenceDoctype,
        'reference_name': referenceName,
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
