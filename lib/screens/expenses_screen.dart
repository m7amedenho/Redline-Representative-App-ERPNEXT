import 'dart:math';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../local_db/sync_job_type.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/sync_engine.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/search_picker.dart';
import '../widgets/swipe_to_confirm_button.dart';
import 'treasury_screen.dart';

enum _Step { chooseType, chooseVehicleSubtype, form }

const _repExpenseTypes = [
  'وجبات',
  'طريق',
  'فنادق وإقامة',
  'أخرى - مصروف مندوب',
];
const _vehicleOtherExpenseType = 'أخرى - مصروف سيارة';
const _vehicleOilExpenseType = 'زيت';

IconData _iconForExpenseType(String name) {
  switch (name) {
    case 'وجبات':
      return Icons.restaurant_rounded;
    case 'طريق':
      return Icons.route_rounded;
    case 'فنادق وإقامة':
      return Icons.hotel_rounded;
    case 'بنزين':
      return Icons.local_gas_station_rounded;
    case 'زيت':
      return Icons.opacity_rounded;
    case 'صيانة':
      return Icons.build_rounded;
    default:
      return Icons.more_horiz_rounded;
  }
}

/// Expenses — rebuilt on the real accounting foundation set up this round:
/// 8 curated `Expense Claim Type` records (the rep only ever sees these,
/// never the raw chart of accounts), a `Treasury` picker for which real
/// account the money moved through, and the "المندوب" Accounting Dimension
/// for per-rep reporting. Every path here does a plain `insert` + a direct
/// [ErpService.submitDoc] — **no workflow, no approval gate** — an explicit
/// product decision confirmed with the user: an expense must land in the
/// books the moment the rep records it.
///
/// Vehicle fuel/maintenance still goes through `Vehicle Log` first (real
/// DocType, tracks odometer/fuel/service history), then auto-creates and
/// submits its own linked `Expense Claim` via the real HRMS RPC
/// `hrms...vehicle_log.make_expense_claim` — see
/// [ErpService.makeExpenseClaimFromVehicleLog]. "أخرى" (vehicle) skips
/// Vehicle Log entirely — it's just a plain claim tagged
/// `[_vehicleOtherExpenseType]`, same as the personal path.
///
/// `license_plate` (→ `Vehicle`) and `service_item` (→
/// `Vehicle Service Item`) are real Link pickers now, not free text — a
/// mistyped plate used to fail with a raw `LinkValidationError`, confirmed
/// live this round. `employee`/`last_odometer` are resolved automatically
/// (the previous version never sent either, despite both being mandatory
/// on the server — every vehicle-log submission was silently broken).
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  _Step _step = _Step.chooseType;
  String? _type; // 'vehicle' | 'personal'
  String? _vehicleSubtype; // 'fuel' | 'maintenance' | 'other'

  PickedRecord? _vehicle;
  num? _lastOdometer;
  bool _loadingLastOdometer = false;

  PickedRecord? _serviceItem;
  PickedRecord? _expenseType;
  TreasuryInfo? _treasury;

  final _odometerController = TextEditingController();
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();

  bool _submitting = false;
  bool _lastSubmitWasQueued = false;
  String? _error;

  bool get _isVehicleLogForm =>
      _type == 'vehicle' &&
      (_vehicleSubtype == 'fuel' || _vehicleSubtype == 'maintenance');

  @override
  void dispose() {
    _odometerController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _handleBack() {
    setState(() {
      _error = null;
      if (_step == _Step.form) {
        if (_type == 'vehicle') {
          _step = _Step.chooseVehicleSubtype;
        } else {
          _step = _Step.chooseType;
          _type = null;
        }
        _vehicleSubtype = null;
      } else if (_step == _Step.chooseVehicleSubtype) {
        _step = _Step.chooseType;
        _type = null;
      }
    });
  }

  void _resetToStart() {
    _step = _Step.chooseType;
    _type = null;
    _vehicleSubtype = null;
    _vehicle = null;
    _lastOdometer = null;
    _serviceItem = null;
    _expenseType = null;
    _treasury = null;
    _odometerController.clear();
    _amountController.clear();
    _notesController.clear();
  }

  void _enterVehicleSubtype(String subtype) {
    setState(() {
      _vehicleSubtype = subtype;
      _step = _Step.form;
      if (subtype == 'other') {
        _expenseType = const PickedRecord(
          name: _vehicleOtherExpenseType,
          label: _vehicleOtherExpenseType,
        );
      } else if (subtype == 'oil') {
        // زيت بيمشي زي "أخرى" — مصروف مباشر بدون Vehicle Log/عداد مسافة،
        // لأنه مش محتاج تتبع كمية وقود أو مسافة زي البنزين/الصيانة.
        _expenseType = const PickedRecord(
          name: _vehicleOilExpenseType,
          label: _vehicleOilExpenseType,
        );
      }
    });
  }

  /// السيارة بتاعة المندوب الحالي لازم تظهر جاهزة من غير ما يدور عليها —
  /// `Vehicle.employee` (Link حقيقي مؤكد من مخطط السيرفر). Best-effort
  /// وصامت تمامًا: لو ملقاش سيارة مرتبطة (أو أكتر من واحدة)، البيكر اليدوي
  /// [_pickVehicle] لسه شغال زي ما هو — ده تحسين مش شرط.
  Future<void> _autoResolveVehicle() async {
    if (_vehicle != null) return;
    try {
      final employee = await ErpService.resolveCurrentEmployee();
      if (employee == null) return;
      final rows = await ErpService.getList(
        'Vehicle',
        filters: [
          ['employee', '=', employee],
        ],
        fields: const ['name', 'license_plate', 'make', 'model'],
        limit: 1,
      );
      if (rows.isEmpty || !mounted) return;
      final v = rows.first;
      final result = PickedRecord(
        name: v['name'] as String,
        label: (v['license_plate'] as String?) ?? v['name'] as String,
        subtitle: [
          if (v['make'] != null) v['make'] as String,
          if (v['model'] != null) v['model'] as String,
        ].join(' '),
      );
      setState(() => _vehicle = result);
      await _fetchLastOdometer(result.name);
    } catch (_) {
      // Best-effort — البيكر اليدوي لسه متاح.
    }
  }

  Future<void> _pickVehicle() async {
    final result = await showSearchPicker(
      context: context,
      title: 'اختر السيارة',
      hintText: 'ابحث برقم اللوحة...',
      search: (query) async {
        final list = await CacheService.getSearchListCached(
          cacheDoctype: 'Vehicle_master',
          fetch: () => ErpService.getList(
            'Vehicle',
            filters: query.isEmpty
                ? null
                : [
                    ['license_plate', 'like', '%$query%'],
                  ],
            fields: const ['name', 'license_plate', 'make', 'model'],
            limit: 20,
          ),
          searchFilter: (row) {
            final name = (row['name'] ?? '').toString().toLowerCase();
            final license = (row['license_plate'] ?? '')
                .toString()
                .toLowerCase();
            final q = query.toLowerCase();
            if (q.isNotEmpty && !name.contains(q) && !license.contains(q)) {
              return false;
            }
            return true;
          },
        );
        return list
            .map(
              (v) => PickedRecord(
                name: v['name'] as String,
                label: (v['license_plate'] as String?) ?? v['name'] as String,
                subtitle: [
                  if (v['make'] != null) v['make'] as String,
                  if (v['model'] != null) v['model'] as String,
                ].join(' '),
              ),
            )
            .toList();
      },
    );
    if (result == null) return;
    setState(() {
      _vehicle = result;
      _lastOdometer = null;
    });
    await _fetchLastOdometer(result.name);
  }

  /// Only submitted logs count. A draft can contain a mistyped reading and
  /// must not become the next log's starting odometer.
  Future<void> _fetchLastOdometer(String vehicleName) async {
    setState(() => _loadingLastOdometer = true);
    try {
      final logs = await ErpService.getList(
        'Vehicle Log',
        filters: [
          ['license_plate', '=', vehicleName],
          ['docstatus', '=', 1],
        ],
        fields: const ['odometer'],
        orderBy: 'date desc, creation desc',
        limit: 1,
      );
      if (logs.isNotEmpty) {
        if (mounted) {
          setState(() => _lastOdometer = logs.first['odometer'] as num?);
        }
        return;
      }
      final vehicleDoc = await ErpService.getDoc('Vehicle', vehicleName);
      if (mounted) {
        setState(() => _lastOdometer = vehicleDoc['last_odometer'] as num?);
      }
    } catch (_) {
      // Best-effort — the field just stays unknown, `last_odometer` sent
      // to the server falls back to the current reading (see submit).
    } finally {
      if (mounted) setState(() => _loadingLastOdometer = false);
    }
  }

  Future<void> _pickServiceItem() async {
    final result = await showSearchPicker(
      context: context,
      title: 'اختر نوع الصيانة',
      hintText: 'ابحث...',
      search: (query) async {
        final list = await CacheService.getSearchListCached(
          cacheDoctype: 'Vehicle Service Item_master',
          searchFilter: (row) => row['name'].toString().toLowerCase().contains(
            query.toLowerCase(),
          ),
          fetch: () => ErpService.getList(
            'Vehicle Service Item',
            filters: query.isEmpty
                ? null
                : [
                    ['name', 'like', '%$query%'],
                  ],
            fields: const ['name'],
            limit: 20,
          ),
        );
        return list
            .map(
              (s) => PickedRecord(
                name: s['name'] as String,
                label: s['name'] as String,
              ),
            )
            .toList();
      },
    );
    if (result != null) setState(() => _serviceItem = result);
  }

  /// كروت اختيار بأيقونة زي بيكر نوع مصروف السيارة بالظبط — مفيش داعي
  /// لصندوق بحث لـ4 خيارات ثابتة معروفة مسبقًا (نفس الأسماء الحقيقية
  /// المتأكد منها على السيرفر)، وده أوضح بصريًا من قايمة نصية.
  Future<void> _pickExpenseType() async {
    final width = (MediaQuery.of(context).size.width - 40 - 12) / 2;
    final result = await showModalBottomSheet<PickedRecord>(
      context: context,
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.card),
        ),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'اختر نوع المصروف',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: _repExpenseTypes.map((name) {
                    return SizedBox(
                      width: width,
                      child: _choiceCard(
                        icon: _iconForExpenseType(name),
                        label: name,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(PickedRecord(name: name, label: name)),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (result != null) setState(() => _expenseType = result);
  }

  Future<void> _pickTreasury() async {
    final result = await pickTreasury(context);
    if (result != null) setState(() => _treasury = result);
  }

  bool get _canSubmitVehicleLog =>
      !_submitting &&
      _vehicle != null &&
      _treasury != null &&
      double.tryParse(_amountController.text.trim()) != null &&
      double.tryParse(_odometerController.text.trim()) != null &&
      (_vehicleSubtype != 'maintenance' || _serviceItem != null);

  bool get _canSubmitExpenseClaim =>
      !_submitting &&
      _expenseType != null &&
      _treasury != null &&
      double.tryParse(_amountController.text.trim()) != null;

  Future<bool> _queueExpense(
    SyncJobType type,
    Map<String, dynamic> payload,
  ) async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      // A durable request key is generated once, before any network request.
      payload['requestId'] = List.generate(
        24,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await SyncEngine().enqueue(type: type, payload: payload);
      _lastSubmitWasQueued = true;
      if (!mounted) return true;
      setState(_resetToStart);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم حفظ الطلب محليًا. تابع اعتماد المصروف وسند الدفع من قائمة الرفع.',
          ),
        ),
      );
      context.push('/sync-queue');
      return true;
    } catch (e) {
      if (mounted) setState(() => _error = handleErpError(context, e));
      return false;
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<bool> _submitVehicleLogPath() async {
    if (!_canSubmitVehicleLog) return false;
    final amount = double.parse(_amountController.text.trim());
    final today = DateTime.now().toIso8601String().split('T').first;
    return _queueExpense(SyncJobType.expenseClaimVehicleLogChain, {
      'licensePlate': _vehicle!.name,
      'date': today,
      'odometer': double.parse(_odometerController.text.trim()),
      'type': _vehicleSubtype == 'fuel' ? 'Fuel' : 'Service',
      if (_vehicleSubtype == 'fuel') 'fuelQty': 1,
      if (_vehicleSubtype == 'fuel') 'price': amount,
      if (_vehicleSubtype != 'fuel')
        'serviceDetail': [
          {
            'service_item': _serviceItem!.name,
            'type': 'Service',
            'frequency': 'Mileage',
            'expense_amount': amount,
          },
        ],
      'expenseType': _vehicleSubtype == 'fuel' ? 'بنزين' : 'صيانة',
      'amount': amount,
      'expenseDate': today,
      'modeOfPayment': _treasury!.modeOfPayment,
      'account': _treasury!.account,
      'note': _notesController.text.trim(),
    });
  }

  Future<bool> _submitExpenseClaimPath() async {
    if (!_canSubmitExpenseClaim) return false;
    return _queueExpense(SyncJobType.expenseClaimPersonalCreate, {
      'expenseType': _expenseType!.name,
      'amount': double.parse(_amountController.text.trim()),
      'expenseDate': DateTime.now().toIso8601String().split('T').first,
      'modeOfPayment': _treasury!.modeOfPayment,
      'account': _treasury!.account,
      'note': _notesController.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(
        title: const Text('تسجيل مصروف'),
        leading: _step == _Step.chooseType
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _handleBack,
              ),
      ),
      body: SafeArea(child: _buildStepBody()),
    );
  }

  Widget _buildStepBody() {
    switch (_step) {
      case _Step.chooseType:
        return _buildChooseTypeStep();
      case _Step.chooseVehicleSubtype:
        return _buildChooseVehicleSubtypeStep();
      case _Step.form:
        return _isVehicleLogForm
            ? _buildVehicleLogForm()
            : _buildExpenseClaimForm();
    }
  }

  Widget _buildChooseTypeStep() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('نوع المصروف'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _choiceCard(
                  icon: Icons.restaurant_rounded,
                  label: 'شخصي',
                  onTap: () => setState(() {
                    _type = 'personal';
                    _step = _Step.form;
                  }),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _choiceCard(
                  icon: Icons.directions_car_rounded,
                  label: 'سيارة',
                  onTap: () {
                    setState(() {
                      _type = 'vehicle';
                      _step = _Step.chooseVehicleSubtype;
                    });
                    _autoResolveVehicle();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildChooseVehicleSubtypeStep() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('نوع مصروف السيارة'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _choiceCard(
                  icon: Icons.local_gas_station_rounded,
                  label: 'وقود',
                  onTap: () => _enterVehicleSubtype('fuel'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choiceCard(
                  icon: Icons.opacity_rounded,
                  label: 'زيت',
                  onTap: () => _enterVehicleSubtype('oil'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choiceCard(
                  icon: Icons.build_rounded,
                  label: 'صيانة',
                  onTap: () => _enterVehicleSubtype('maintenance'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _choiceCard(
                  icon: Icons.more_horiz_rounded,
                  label: 'أخرى',
                  onTap: () => _enterVehicleSubtype('other'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _choiceCard({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
      elevation: 1,
      shadowColor: Colors.black.withValues(alpha: 0.06),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: AppColors.accent, size: 32),
              const SizedBox(height: 10),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVehicleLogForm() {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              _label('السيارة'),
              _pickerField(
                label: _vehicle?.label,
                hint: 'اختر السيارة',
                onTap: _pickVehicle,
              ),
              if (_vehicle != null) ...[
                const SizedBox(height: 4),
                Text(
                  _loadingLastOdometer
                      ? 'جاري تحميل آخر قراءة...'
                      : (_lastOdometer != null
                            ? 'آخر قراءة مسجلة: ${_lastOdometer!.toStringAsFixed(0)}'
                            : 'لا توجد قراءة سابقة (أول تسجيل لهذه السيارة)'),
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 11.5,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _label('قراءة العداد الحالية'),
              TextFormField(
                controller: _odometerController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: 'كم'),
                onChanged: (_) => setState(() {}),
              ),
              if (_vehicleSubtype == 'maintenance') ...[
                const SizedBox(height: 16),
                _label('نوع الصيانة'),
                _pickerField(
                  label: _serviceItem?.label,
                  hint: 'اختر نوع الصيانة',
                  onTap: _pickServiceItem,
                ),
              ],
              const SizedBox(height: 16),
              _label(
                _vehicleSubtype == 'fuel' ? 'تكلفة الوقود' : 'تكلفة الصيانة',
              ),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(hintText: '0.00'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              _label('الخزنة'),
              _pickerField(
                label: _treasury?.treasuryName,
                hint: 'اختر الخزنة اللي دفعت منها',
                onTap: _pickTreasury,
              ),
              const SizedBox(height: 16),
              _label('ملاحظات '),
              TextFormField(
                controller: _notesController,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'تفاصيل إضافية...'),
              ),
              if (_error != null) ...[const SizedBox(height: 12), _errorRow()],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Opacity(
            opacity: _canSubmitVehicleLog ? 1 : 0.4,
            child: IgnorePointer(
              ignoring: !_canSubmitVehicleLog,
              child: SwipeToConfirmButton(
                label: 'اسحب لتسجيل المصروف',
                confirmedLabel: 'تم التسجيل',
                onConfirmed: _submitVehicleLogPath,
                wasQueued: () => _lastSubmitWasQueued,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExpenseClaimForm() {
    final hasPresetType =
        _type == 'vehicle' &&
        (_vehicleSubtype == 'other' || _vehicleSubtype == 'oil');

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (!hasPresetType) ...[
                _label('نوع المصروف'),
                _pickerField(
                  label: _expenseType?.label,
                  hint: 'اختر نوع المصروف',
                  onTap: _pickExpenseType,
                  leadingIcon: _expenseType != null
                      ? _iconForExpenseType(_expenseType!.name)
                      : null,
                ),
                const SizedBox(height: 16),
              ],
              _label('المبلغ'),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(hintText: '0.00'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              _label('الخزنة'),
              _pickerField(
                label: _treasury?.treasuryName,
                hint: 'اختر الخزنة اللي دفعت منها',
                onTap: _pickTreasury,
              ),
              const SizedBox(height: 16),
              _label('ملاحظات '),
              TextFormField(
                controller: _notesController,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'تفاصيل إضافية...'),
              ),
              if (_error != null) ...[const SizedBox(height: 12), _errorRow()],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Opacity(
            opacity: _canSubmitExpenseClaim ? 1 : 0.4,
            child: IgnorePointer(
              ignoring: !_canSubmitExpenseClaim,
              child: SwipeToConfirmButton(
                label: 'اسحب لتسجيل المصروف',
                confirmedLabel: 'تم التسجيل',
                onConfirmed: _submitExpenseClaimPath,
                wasQueued: () => _lastSubmitWasQueued,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _pickerField({
    required String? label,
    required String hint,
    required VoidCallback onTap,
    IconData? leadingIcon,
  }) {
    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.field),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.field),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, color: AppColors.accent, size: 18),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  label ?? hint,
                  style: TextStyle(
                    color: label == null ? AppColors.midGray : AppColors.black,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              const Icon(Icons.chevron_left_rounded, color: AppColors.midGray),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _errorRow() {
    return Row(
      children: [
        const Icon(
          Icons.error_outline_rounded,
          color: AppColors.accent,
          size: 16,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _error!,
            style: const TextStyle(color: AppColors.accent, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
