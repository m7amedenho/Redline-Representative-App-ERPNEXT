import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../widgets/refusal_card.dart';
import '../widgets/leave_guard.dart';
import '../widgets/attachment_field.dart';
import '../widgets/form_parts.dart';
import '../utils/attachment_draft.dart';
import '../utils/arabic_search.dart';
import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/sync_engine.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/expense_export.dart' show noteWithCar;
import '../utils/expense_input.dart';
import '../utils/treasury_funds.dart';
import '../widgets/low_balance_card.dart';
import '../widgets/money_flight.dart';
import '../widgets/search_picker.dart';
import '../widgets/swipe_to_confirm_button.dart';
import 'document_detail_screen.dart';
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

/// The queue stores one request ID per expense. Server replay creates the
/// claim and payment together, including a log for fuel or maintenance.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key, this.assignedVehicle});
  final PickedRecord? assignedVehicle;

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.assignedVehicle != null) {
      _vehicle = widget.assignedVehicle;
      _type = 'vehicle';
      _step = _Step.chooseVehicleSubtype;
      _fetchLastOdometer(_vehicle!.name);
    }
  }

  _Step _step = _Step.chooseType;
  String? _type; // 'vehicle' | 'personal'
  String? _vehicleSubtype; // 'fuel' | 'maintenance' | 'other'

  PickedRecord? _vehicle;
  num? _lastOdometer;
  bool _loadingLastOdometer = false;

  PickedRecord? _serviceItem;
  PickedRecord? _expenseType;
  TreasuryInfo? _treasury;

  final _fuelController = TextEditingController();
  final _odometerController = TextEditingController();
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();

  bool _submitting = false;
  bool _lastSubmitWasQueued = false;
  String? _error;

  bool get _isVehicleLogForm =>
      _type == 'vehicle' &&
      (_vehicleSubtype == 'fuel' || _vehicleSubtype == 'maintenance');

  final _attachments = AttachmentDraft();

  @override
  void dispose() {
    _fuelController.dispose();
    _odometerController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    // Still being saved: the files are on their way to the queue.
    if (!_submitting) _attachments.dispose();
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
    _fuelController.clear();
    _odometerController.clear();
    _amountController.clear();
    _notesController.clear();
  }

  void _enterVehicleSubtype(String subtype) {
    setState(() {
      _vehicleSubtype = subtype;
      _step = _Step.form;
      _autoResolveVehicle();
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
      final rows = await ErpService.myVehicles();
      if (rows.length != 1 ||
          !mounted ||
          _vehicle != null ||
          _type != 'vehicle') {
        return;
      }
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
        final list = await ErpService.myVehicles(query: query.trim());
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
    if (!mounted || result == null) return;
    setState(() {
      if (_vehicle?.name != result.name) _odometerController.clear();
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
      final logs = await ErpService.getListSaved(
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
        if (mounted && _vehicle?.name == vehicleName) {
          setState(() => _lastOdometer = logs.first['odometer'] as num?);
        }
        return;
      }
      final vehicleDoc = (await ErpService.getDocSaved(
        'Vehicle',
        vehicleName,
      )).doc;
      if (mounted && _vehicle?.name == vehicleName) {
        setState(() => _lastOdometer = vehicleDoc['last_odometer'] as num?);
      }
    } catch (_) {
      // Best-effort — the field just stays unknown, `last_odometer` sent
      // to the server falls back to the current reading (see submit).
    } finally {
      if (mounted && _vehicle?.name == vehicleName) {
        setState(() => _loadingLastOdometer = false);
      }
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
          query: query,
          fetch: () => ErpService.getList(
            'Vehicle Service Item',
            filters: query.isEmpty
                ? null
                : [
                    ['name', 'like', arabicLike(query)],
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
    final result = await pickTreasury(context, spending: true);
    if (result != null) setState(() => _treasury = result);
  }

  bool get _canSubmitVehicleLog =>
      !_submitting &&
      _vehicle != null &&
      _treasury != null &&
      expenseNumber(_amountController.text) != null &&
      !_loadingLastOdometer &&
      expenseMileage(_odometerController.text, _lastOdometer) != null &&
      (_vehicleSubtype != 'fuel' ||
          expenseNumber(_fuelController.text) != null) &&
      (_vehicleSubtype != 'maintenance' || _serviceItem != null);

  bool get _canSubmitExpenseClaim =>
      !_submitting &&
      _expenseType != null &&
      _treasury != null &&
      expenseNumber(_amountController.text) != null;

  /// False, with the card that says so, when the treasury holds less than
  /// [amount]. An unknown balance is left to the server.
  Future<bool> _treasuryCovers(TreasuryInfo treasury, num amount) async {
    final balance = await spendableBalance(treasury);
    if (balance == null || fundsCover(balance, amount)) return true;
    if (mounted) await _showLowBalance(treasury, amount, balance);
    return false;
  }

  Future<void> _showLowBalance(
    TreasuryInfo treasury,
    num amount,
    num? balance,
  ) async {
    final another = await showLowBalance(
      context,
      treasury: treasury.treasuryName,
      amount: amount,
      balance: balance,
    );
    if (another && mounted) await _pickTreasury();
  }

  Future<bool> _queueExpense(
    SyncJobType type,
    Map<String, dynamic> payload,
  ) async {
    final treasury = _treasury!;
    final amount = payload['amount'] as num;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      if (!await _treasuryCovers(treasury, amount)) return false;
      // A durable request key is generated once, before any network request.
      payload['requestId'] = List.generate(
        24,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      // Always persisted first (durable + idempotent requestId), then sent
      // immediately when the server is reachable. The user is only told it
      // is "queued" when it actually could not be sent right now.
      final engine = SyncEngine();
      final files = _attachments.paths;
      final jobId = await _attachments.handOver(
        (paths) =>
            engine.enqueue(type: type, payload: payload, attachments: paths),
      );
      final job = await engine.waitForJob(jobId);
      if (job?.status != SyncJobStatus.failed.name) {
        _lastSubmitWasQueued = job?.status != SyncJobStatus.success.name;
        await SwipeToConfirmButton.celebrate();
      }
      if (!mounted) return true;
      final messenger = ScaffoldMessenger.of(context);
      if (job?.status == SyncJobStatus.success.name) {
        // So that the next one, even offline, starts from what is left.
        unawaited(fetchTreasuryBalances([treasury.name]));
        setState(_resetToStart);
        if (job case SyncJob(:final resultDoctype?, :final resultName?)) {
          context.push(documentDetailRoute(resultDoctype, resultName));
        }
        // Over the document, which is already opening below it.
        MoneyFlight.show(context, 'تم تسجيل المصروف');
        return true;
      }
      if (job?.status == SyncJobStatus.failed.name) {
        // Rejected by the server: keep the form so the rep can fix it.
        await _attachments.takeBack(files);
        if (!mounted) return false;
        setState(() => _error = job?.lastError ?? 'رفض الخادم تسجيل المصروف.');
        if (isLowBalance(job?.lastError)) {
          // Nothing was recorded: the form is sent again once it is put right.
          await engine.discard(job!);
          if (mounted) await _showLowBalance(treasury, amount, null);
        }
        return false;
      }
      setState(_resetToStart);
      if (job == null) SyncEngine.onQueued?.call();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            job == null
                ? 'الخادم غير متاح الآن. تم حفظ المصروف وسيُرسل تلقائيًا عند عودة الاتصال.'
                : 'تعذر تأكيد الإرسال. راجع المصروف في قائمة الرفع.',
          ),
          action: SnackBarAction(
            label: 'قائمة الرفع',
            onPressed: () => context.push('/sync-queue'),
          ),
        ),
      );
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _error = handleErpError(context, e));
        showServerRefusal(context, e);
      }
      return false;
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<bool> _submitVehicleLogPath() async {
    if (!_canSubmitVehicleLog) return false;
    final amount = expenseNumber(_amountController.text)!;
    final today = DateTime.now().toIso8601String().split('T').first;
    final litres = expenseNumber(_fuelController.text);
    return _queueExpense(SyncJobType.expenseClaimVehicleLogChain, {
      'licensePlate': _vehicle!.name,
      'date': today,
      'odometer': expenseMileage(_odometerController.text, _lastOdometer)!,
      'type': _vehicleSubtype == 'fuel' ? 'Fuel' : 'Service',
      if (_vehicleSubtype == 'fuel') 'fuelQty': litres!,
      if (_vehicleSubtype == 'fuel') 'price': amount / litres!,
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
      'amount': expenseNumber(_amountController.text)!,
      'expenseDate': DateTime.now().toIso8601String().split('T').first,
      'modeOfPayment': _treasury!.modeOfPayment,
      'account': _treasury!.account,
      'note': noteWithCar(
        _type == 'vehicle' ? _vehicle?.label : null,
        _notesController.text.trim(),
      ),
    });
  }

  @override
  Widget build(BuildContext context) {
    return LeaveGuard(
      hasUnsaved: () =>
          !_submitting &&
          (_amountController.text.trim().isNotEmpty ||
              _fuelController.text.trim().isNotEmpty ||
              _odometerController.text.trim().isNotEmpty ||
              _notesController.text.trim().isNotEmpty ||
              _attachments.paths.isNotEmpty),
      onBack: _step == _Step.chooseType ? null : _handleBack,
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(
          title: const Text('تسجيل مصروف'),
          leading: _step == _Step.chooseType
              ? null
              : BackButton(onPressed: _handleBack),
        ),
        body: SafeArea(child: _buildStepBody()),
      ),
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
                  label: 'مصروف شخصي',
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
                  label: 'مصروف سيارة',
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
          for (final pair in const [
            [
              ('fuel', 'وقود', Icons.local_gas_station_rounded),
              ('oil', 'زيت', Icons.opacity_rounded),
            ],
            [
              ('maintenance', 'صيانة', Icons.build_rounded),
              ('other', 'أخرى', Icons.more_horiz_rounded),
            ],
          ]) ...[
            Row(
              children: [
                for (final (index, (kind, label, icon)) in pair.indexed) ...[
                  if (index > 0) const SizedBox(width: 12),
                  Expanded(
                    child: _choiceCard(
                      icon: icon,
                      label: label,
                      onTap: () => _enterVehicleSubtype(kind),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
          ],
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
              Icon(icon, color: AppColors.accentInk, size: 40),
              const SizedBox(height: 10),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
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
                leadingIcon: Icons.directions_car_rounded,
              ),
              if (_vehicle != null) ...[
                const SizedBox(height: 4),
                Text(
                  _loadingLastOdometer
                      ? 'جارٍ تحميل آخر قراءة...'
                      : (_lastOdometer != null
                            ? 'آخر قراءة مسجلة: ${_lastOdometer!.toStringAsFixed(0)}'
                            : 'القراءة السابقة غير متاحة'),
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
                decoration: const InputDecoration(
                  hintText: 'القراءة الحالية',
                  suffixText: 'كم',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_vehicleSubtype == 'fuel') ...[
                const SizedBox(height: 16),
                _label('كمية الوقود باللتر'),
                TextFormField(
                  controller: _fuelController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    hintText: '0.00',
                    suffixText: 'لتر',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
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
                decoration: const InputDecoration(
                  hintText: '0.00',
                  suffixText: 'ج.م',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              _label('الخزنة'),
              _pickerField(
                label: _treasury?.treasuryName,
                hint: 'اختر الخزنة التي دُفع منها',
                onTap: _pickTreasury,
                leadingIcon: Icons.account_balance_wallet_rounded,
              ),
              const SizedBox(height: 16),
              _label('ملاحظات'),
              TextFormField(
                controller: _notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'اكتب تفاصيل المصروف',
                ),
              ),
              AttachmentField(draft: _attachments),
              if (_error != null) ...[const SizedBox(height: 12), _errorRow()],
            ],
          ),
        ),
        SubmitBar(
          enabled: _canSubmitVehicleLog,
          missing: [
            if (_vehicle == null) 'السيارة',
            if (!_loadingLastOdometer &&
                expenseMileage(_odometerController.text, _lastOdometer) == null)
              'قراءة العداد',
            if (_vehicleSubtype == 'fuel' &&
                expenseNumber(_fuelController.text) == null)
              'كمية الوقود',
            if (_vehicleSubtype == 'maintenance' && _serviceItem == null)
              'نوع الصيانة',
            if (expenseNumber(_amountController.text) == null) 'التكلفة',
            if (_treasury == null) 'الخزنة',
          ],
          child: SwipeToConfirmButton(
            label: 'اسحب لتسجيل المصروف',
            confirmedLabel: 'تم التسجيل',
            onConfirmed: _submitVehicleLogPath,
            wasQueued: () => _lastSubmitWasQueued,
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
              ] else ...[
                _label('السيارة'),
                _pickerField(
                  label: _vehicle?.label,
                  hint: 'اختر السيارة',
                  onTap: _pickVehicle,
                  leadingIcon: Icons.directions_car_rounded,
                ),
                const SizedBox(height: 16),
              ],
              _label('المبلغ'),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  hintText: '0.00',
                  suffixText: 'ج.م',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              _label('الخزنة'),
              _pickerField(
                label: _treasury?.treasuryName,
                hint: 'اختر الخزنة التي دُفع منها',
                onTap: _pickTreasury,
                leadingIcon: Icons.account_balance_wallet_rounded,
              ),
              const SizedBox(height: 16),
              _label('ملاحظات'),
              TextFormField(
                controller: _notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'اكتب تفاصيل المصروف',
                ),
              ),
              AttachmentField(draft: _attachments),
              if (_error != null) ...[const SizedBox(height: 12), _errorRow()],
            ],
          ),
        ),
        SubmitBar(
          enabled: _canSubmitExpenseClaim,
          missing: [
            if (_expenseType == null) 'نوع المصروف',
            if (expenseNumber(_amountController.text) == null) 'المبلغ',
            if (_treasury == null) 'الخزنة',
          ],
          child: SwipeToConfirmButton(
            label: 'اسحب لتسجيل المصروف',
            confirmedLabel: 'تم التسجيل',
            onConfirmed: _submitExpenseClaimPath,
            wasQueued: () => _lastSubmitWasQueued,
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
    return PickerField(
      icon: leadingIcon ?? Icons.list_rounded,
      hint: hint,
      value: label,
      onTap: onTap,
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
          color: AppColors.danger,
          size: 16,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _error!,
            style: const TextStyle(color: AppColors.danger, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
