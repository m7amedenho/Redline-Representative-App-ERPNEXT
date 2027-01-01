import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../widgets/leave_guard.dart';
import '../widgets/attachment_field.dart';
import '../utils/attachment_draft.dart';
import '../services/cache_service.dart';
import '../utils/arabic_search.dart';
import '../local_db/sync_job_type.dart';
import '../services/erp_service.dart';
import '../services/location_capture_service.dart';
import '../services/sync_engine.dart';
import '../services/sync_status_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/activity_report.dart';
import '../widgets/activity_report.dart';
import '../widgets/due_visits_list.dart';
import '../widgets/search_picker.dart';
import '../widgets/swipe_to_confirm_button.dart';

/// زيارات العملاء. تابين، والسيرفر هو اللي بيحدد كل واحد يشوف إيه:
/// - "زياراتي": تقرير شغل المستخدم نفسه بخط السير على الخريطة.
/// - "عملاء متأخرين": العملاء اللي لم تتم زيارتهم أو اتأخرت، كل عميل تحت
///   المندوب المسؤول عنه.
class CustomerVisitsScreen extends StatefulWidget {
  const CustomerVisitsScreen({super.key});

  @override
  State<CustomerVisitsScreen> createState() => _CustomerVisitsScreenState();
}

class _CustomerVisitsScreenState extends State<CustomerVisitsScreen> {
  final _report = GlobalKey<ActivityReportState>();
  final _due = GlobalKey<DueVisitsTabState>();

  /// نتيجة الشيت: `true` = اتسجلت زيارة، [PickedRecord] = "روح لتحصيل" —
  /// التنقّل الفعلي بيحصل هنا بعد ما الشيت يقفل تمامًا (`context` بتاع
  /// الشاشة نفسها، مضمون صالح طول ما الشاشة لسه موجودة)، مش من جوه
  /// الشيت وهو بيتقفل في نفس اللحظة — ده كان بيسبب تنقّل مش موثوق على
  /// بعض الأجهزة.
  Future<void> _logVisit({PickedRecord? presetCustomer}) async {
    final result = await showModalBottomSheet<Object?>(
      context: context,
      // Pulling it down would skip the question about unsaved text.
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      builder: (context) => LogVisitSheet(presetCustomer: presetCustomer),
    );
    if (result == true) {
      _report.currentState?.reload();
      _due.currentState?.reload();
    } else if (result is PickedRecord) {
      if (!mounted) return;
      context.push('/payment-entry', extra: result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(
          title: const Text('زيارات العملاء'),
          bottom: TabBar(
            labelColor: AppColors.black,
            indicatorColor: AppColors.accent,
            tabs: const [
              Tab(text: 'زياراتي'),
              Tab(text: 'عملاء متأخرين'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _logVisit(),
          backgroundColor: AppColors.white,
          foregroundColor: AppColors.accent,
          icon: const Icon(Icons.add_location_alt_rounded),
          label: const Text('تسجيل زيارة'),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [
              ActivityReport(key: _report, mine: true),
              DueVisitsTab(
                key: _due,
                onLogVisit: (customer, label) => _logVisit(
                  presetCustomer: PickedRecord(name: customer, label: label),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// حوار تسجيل زيارة — يلتقط GPS تلقائيًا ويمنع الحفظ لو تعذر
/// تحديد الموقع، لضمان أن كل Customer Visit جديد يحمل نقطة خريطة فعلية.
class LogVisitSheet extends StatefulWidget {
  @visibleForTesting
  const LogVisitSheet({super.key, this.presetCustomer, this.types});

  final PickedRecord? presetCustomer;

  /// Instead of asking the server, in tests.
  final List<String>? types;

  @override
  State<LogVisitSheet> createState() => _LogVisitSheetState();
}

class _LogVisitSheetState extends State<LogVisitSheet> {
  PickedRecord? _customer;

  /// From ERPNext — see [ErpService.visitTypes]. `null` until loaded.
  List<String>? _visitTypes;
  String? _visitType;
  final _notesController = TextEditingController();
  final _newNameController = TextEditingController();
  final _receiptController = TextEditingController();
  bool _submitting = false;
  bool _lastSubmitWasQueued = false;
  String? _error;
  String? _receiptError;

  @override
  void initState() {
    super.initState();
    _customer = widget.presetCustomer;
    _loadVisitTypes();
  }

  Future<void> _loadVisitTypes() async {
    final all = widget.types ?? await ErpService.visitTypes();
    if (!mounted) return;
    // The customer is already known here, so he is not a new one.
    final types = [
      for (final type in all)
        if (type != newCustomerVisit || widget.presetCustomer == null) type,
    ];
    setState(() {
      _visitTypes = types;
      if (_visitType == null || !types.contains(_visitType)) {
        _visitType = types.isNotEmpty ? types.first : null;
      }
    });
  }

  final _attachments = AttachmentDraft();

  /// Somebody not recorded yet: a name is written instead of being chosen.
  bool get _isNew => _visitType == newCustomerVisit;

  bool get _ready => _isNew
      ? _newNameController.text.trim().isNotEmpty &&
            _notesController.text.trim().isNotEmpty
      : _customer != null;

  @override
  void dispose() {
    _notesController.dispose();
    _newNameController.dispose();
    _receiptController.dispose();
    // Still being saved: the files are on their way to the queue.
    if (!_submitting) _attachments.dispose();
    super.dispose();
  }

  Future<void> _pickCustomer() async {
    List<String> territories;
    try {
      territories = await ErpService.getExpandedUserTerritories();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تحديد مناطقك — تحقق من الاتصال بالإنترنت'),
        ),
      );
      return;
    }
    if (!mounted) return;
    final result = await showSearchPicker(
      context: context,
      title: 'اختر العميل',
      hintText: 'ابحث باسم العميل...',
      search: (query) async {
        final filters = <List<dynamic>>[
          if (query.isNotEmpty) ['customer_name', 'like', arabicLike(query)],
          if (territories.length == 1)
            ['territory', '=', territories.first]
          else if (territories.isNotEmpty)
            ['territory', 'in', territories],
        ];
        final list = await CacheService.getSearchListCached(
          cacheDoctype: 'Customer_master',
          query: query,
          searchFilter: (row) =>
              territories.isEmpty || territories.contains(row['territory']),
          fetch: () => ErpService.getList(
            'Customer',
            filters: filters.isEmpty ? null : filters,
            fields: const [
              'name',
              'customer_name',
              'territory',
              'disabled',
              'is_frozen',
            ],
            limit: 100,
          ),
        );
        return list
            .map(
              (c) => PickedRecord(
                name: c['name'] as String,
                label: (c['customer_name'] as String?) ?? c['name'] as String,
                subtitle: ErpService.customerPickerSubtitle(
                  c,
                  prefix: c['territory'] as String?,
                ),
                enabled: ErpService.isCustomerSelectable(c),
              ),
            )
            .toList();
      },
    );
    if (result != null) setState(() => _customer = result);
  }

  Future<String?> _captureLocationGeoJson() async {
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

  /// بيقفل شيت تسجيل الزيارة وياخده مباشرة لشاشة "تحصيل من عميل" الحقيقية
  /// بنفس العميل جاهز — بدل ما يسجل زيارة "تحصيل" من غير ما يعمل التحصيل
  /// الفعلي فعلاً.
  void _goToCollection() {
    final customer = _customer;
    if (customer == null) return;
    // بيقفل الشيت بس ويرجّع العميل كنتيجة — التنقّل الفعلي بيحصل بعدين في
    // `_CustomerVisitsScreenState._logVisit`، مش هنا، عشان منستخدمش context
    // الشيت لحظة ما هو بيتقفل.
    Navigator.of(context).pop(customer);
  }

  /// `false` هنا معناها فشل حقيقي — [SwipeToConfirmButton] بيعكسها كحالة
  /// حمراء بدل ما يفترض النجاح لمجرد إن حركة السحب خلصت.
  Future<bool> _submit() async {
    if (!_ready) return false;
    final customer = _isNew ? null : _customer;
    if (_visitType == null) {
      setState(() => _error = 'اختر نوع الزيارة');
      return false;
    }
    // رقم الوصل إجباري لو الزيارة "تحصيل" — لا معنى لتسجيل تحصيل بدون
    // إثبات الوصل الورقي اللي اتحصّل بيه.
    final receipt = _receiptController.text.trim();
    if (_visitType == 'تحصيل' && receipt.isEmpty) {
      setState(() => _receiptError = 'رقم الوصل مطلوب لتسجيل تحصيل');
      return false;
    }
    setState(() {
      _submitting = true;
      _error = null;
      _receiptError = null;
      _lastSubmitWasQueued = false;
    });
    // Declared outside the `try` so `catch` can still reach it to enqueue
    // an offline job.
    Map<String, dynamic>? body;
    try {
      final location = await _captureLocationGeoJson();
      if (location == null) {
        if (!mounted) return false;
        setState(() {
          _error =
              'لا يمكن تسجيل الزيارة بدون الموقع. شغّل GPS وامنح التطبيق صلاحية الموقع.';
        });
        await _openRelevantLocationSettings();
        return false;
      }
      body = <String, dynamic>{
        if (customer == null)
          'customer_name': _newNameController.text.trim()
        else
          'customer': customer.name,
        'visit_type': _visitType,
        if (_visitType == 'تحصيل' && receipt.isNotEmpty)
          'receipt_number': receipt,
        if (customer?.subtitle?.isNotEmpty ?? false)
          'territory': customer!.subtitle!.split(' • ').first,
        if (_notesController.text.trim().isNotEmpty)
          'notes': _notesController.text.trim(),
        'location': location,
      };

      if (!SyncStatusService().isOnline) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.customerVisitCreate,
            payload: {...body!, 'visit_datetime': visitTimeNow()},
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        if (!mounted) return true;
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يوجد اتصال — تم حفظ الزيارة وستُرسل تلقائيًا'),
          ),
        );
        return true;
      }

      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson != null) body['sales_person'] = salesPerson;
      final created = await ErpService.createDoc('Customer Visit', body);
      await _attachments.attachTo('Customer Visit', created['name'] as String?);
      if (!mounted) return true;
      Navigator.of(context).pop(true);
      final createdName = created['name'] as String?;
      if (createdName != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('تم تسجيل الزيارة بنجاح')));
      }
      return true;
    } catch (e) {
      final capturedBody = body;
      if (e is ErpException &&
          e.isConnectivityFailure &&
          capturedBody != null) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.customerVisitCreate,
            payload: {...capturedBody, 'visit_datetime': visitTimeNow()},
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        if (!mounted) return true;
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر الاتصال — تم حفظ الزيارة وستُرسل تلقائيًا'),
          ),
        );
        return true;
      }
      if (!mounted) return false;
      final message = handleErpError(context, e);
      if (message == null) return false;
      setState(() => _error = message);
      return false;
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openRelevantLocationSettings() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
      return;
    }
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      await Geolocator.openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LeaveGuard(
      hasUnsaved: () =>
          !_submitting &&
          (_notesController.text.trim().isNotEmpty ||
              _newNameController.text.trim().isNotEmpty ||
              _receiptController.text.trim().isNotEmpty),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'تسجيل زيارة',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 16),
                if (_isNew) ...[
                  TextFormField(
                    controller: _newNameController,
                    maxLength: 140,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'اسم العميل الجديد',
                      helperText: 'لا يلزم أن يكون مسجلًا من قبل',
                      counterText: '',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ] else
                  Material(
                    color: AppColors.lightGray,
                    borderRadius: BorderRadius.circular(AppRadius.field),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.field),
                      onTap: widget.presetCustomer != null
                          ? null
                          : _pickCustomer,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(
                              Icons.storefront_rounded,
                              color: AppColors.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _customer?.label ?? 'اختر العميل',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: _customer == null
                                      ? AppColors.midGray
                                      : AppColors.black,
                                ),
                              ),
                            ),
                            if (widget.presetCustomer == null)
                              const Icon(
                                Icons.chevron_left_rounded,
                                color: AppColors.midGray,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'نوع الزيارة',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                if (_visitTypes == null)
                  const LinearProgressIndicator()
                else if (_visitTypes!.isEmpty)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'تعذر تحميل أنواع الزيارة من الخادم',
                          style: TextStyle(
                            color: AppColors.accent,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _visitTypes = null);
                          _loadVisitTypes();
                        },
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 8,
                    children: _visitTypes!.map((type) {
                      final selected = _visitType == type;
                      return ChoiceChip(
                        label: Text(type),
                        selected: selected,
                        selectedColor: AppColors.accent,
                        labelStyle: TextStyle(
                          color: selected ? AppColors.white : AppColors.black,
                          fontWeight: FontWeight.w700,
                        ),
                        onSelected: (_) => setState(() {
                          _visitType = type;
                          _receiptError = null;
                        }),
                      );
                    }).toList(),
                  ),
                if (_visitType == 'تحصيل') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _receiptController,
                    decoration: InputDecoration(
                      hintText: 'رقم الوصل (إن تم التحصيل)',
                      errorText: _receiptError,
                    ),
                    onChanged: (_) {
                      if (_receiptError != null) {
                        setState(() => _receiptError = null);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _customer == null ? null : _goToCollection,
                    icon: const Icon(Icons.payments_rounded, size: 18),
                    label: const Text('الذهاب لتحصيل جديد من هذا العميل'),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesController,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: _isNew
                        ? 'ما الذي تم في الزيارة؟'
                        : 'ملاحظات (اختياري)...',
                  ),
                  onChanged: (_) {
                    if (_isNew) setState(() {});
                  },
                ),
                AttachmentField(draft: _attachments),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Opacity(
                  opacity: (!_ready || _submitting) ? 0.4 : 1,
                  child: IgnorePointer(
                    ignoring: !_ready || _submitting,
                    child: SwipeToConfirmButton(
                      label: 'اسحب لحفظ الزيارة',
                      confirmedLabel: 'تم الحفظ',
                      onConfirmed: _submit,
                      wasQueued: () => _lastSubmitWasQueued,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
