import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';

import '../widgets/battery_card.dart';
import '../widgets/company_setting.dart';
import '../utils/companies.dart';
import '../services/auth_service.dart';
import '../services/calendar_service.dart';
import '../services/erp_service.dart';
import '../services/sync_status_service.dart';
import '../utils/app_version.dart';
import '../utils/user_photo.dart';
import '../widgets/update_gate.dart';
import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../theme/app_theme.dart';
import '../utils/due_reminders.dart';
import '../widgets/pin_pad.dart';
import '../widgets/reminder_sheet.dart';

/// Who is signed in, and every setting: reminders, sending, security, about.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _isLoggingOut = false;
  bool _biometricEnabled = true;
  bool _biometricSupported = true;
  bool _loadingBiometricSetting = true;
  bool _pinEnabled = false;
  DueReminders? _reminders;
  Map<String, dynamic> _profile = const {};
  Uint8List? _photo;
  String? _salesPerson, _warehouse;

  @override
  void initState() {
    super.initState();
    Companies.instance.refresh();
    _loadBiometricSetting();
    unawaited(_loadProfile());
    unawaited(_loadPhoto());
    CalendarService.reminders().then((saved) {
      if (mounted) setState(() => _reminders = saved);
    });
  }

  /// All of it is kept on the phone, so it shows without a connection.
  Future<void> _loadProfile() async {
    try {
      final profile = await AuthService.localProfile();
      if (mounted) setState(() => _profile = profile);
      final person = await ErpService.resolveCurrentSalesPerson();
      if (mounted) setState(() => _salesPerson = person);
      final warehouses = await ErpService.getCurrentRepSellingWarehouses();
      if (mounted) setState(() => _warehouse = warehouses.firstOrNull);
    } catch (_) {
      // What is unknown is left out.
    }
  }

  Future<void> _loadPhoto() async {
    try {
      final photo = await UserPhoto.load(
        onSaved: (saved) {
          if (mounted) setState(() => _photo = saved);
        },
      );
      if (mounted) setState(() => _photo = photo);
    } catch (_) {}
  }

  String get _name => '${_profile['full_name'] ?? ''}'.trim();
  String get _email => '${_profile['user'] ?? _profile['name'] ?? ''}'.trim();

  /// The highest of the user's roles in the approvals.
  String? get _position {
    final roles = _profile['roles'];
    if (roles is! List) return null;
    for (final (role, label) in const [
      ('WF - General Manager', 'المدير العام'),
      ('WF - Accounts Manager', 'مدير الحسابات'),
      ('WF - Region Manager', 'مدير منطقة'),
      ('WF - Sales Rep', 'مندوب مبيعات'),
    ]) {
      if (roles.contains(role)) return label;
    }
    return null;
  }

  Future<void> _chooseReminders() async {
    final chosen = await showReminderSheet(context);
    if (chosen != null && mounted) setState(() => _reminders = chosen);
  }

  Future<void> _togglePin(bool value) async {
    if (value) {
      final saved = await showPinSetupSheet(context);
      final hasPin = await AuthService.hasPin();
      if (mounted) setState(() => _pinEnabled = hasPin);
      if (saved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تفعيل الدخول بالرقم السري.')),
        );
      }
    } else {
      await AuthService.removePin();
      if (mounted) setState(() => _pinEnabled = false);
    }
  }

  Future<void> _loadBiometricSetting() async {
    final hasPin = await AuthService.hasPin();
    if (mounted) setState(() => _pinEnabled = hasPin);
    final enabled = await AuthService.isBiometricEnabled();
    bool supported = true;
    try {
      final auth = LocalAuthentication();
      final canCheck = await auth.canCheckBiometrics;
      final deviceSupported = await auth.isDeviceSupported();
      supported = canCheck || deviceSupported;
    } catch (_) {
      supported = false;
    }
    if (!mounted) return;
    setState(() {
      _biometricEnabled = enabled;
      _biometricSupported = supported;
      _loadingBiometricSetting = false;
    });
  }

  Future<void> _toggleBiometric(bool value) async {
    setState(() => _biometricEnabled = value);
    await AuthService.setBiometricEnabled(value);
  }

  Future<void> _confirmLogout() async {
    final jobs = await (AppDatabase.instance.jobsOf(
      await AuthService.owners(),
    )..where((t) => t.status.isNotIn([SyncJobStatus.success.name]))).get();
    if (!mounted) return;
    // Files stay on the phone until their owner signs in again; documents
    // must be sent first.
    final files = jobs
        .where((job) => job.jobType == SyncJobType.photoAttach.name)
        .length;
    if (jobs.length > files) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لديك عمليات لم يكتمل رفعها. ارفعها أو راجعها من قائمة الرفع قبل تسجيل الخروج.',
          ),
        ),
      );
      context.push('/sync-queue');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        title: const Text('تسجيل الخروج'),
        content: Text(
          files == 0
              ? 'هل أنت متأكد من رغبتك في تسجيل الخروج؟'
              : 'عدد المرفقات التي لم تُرفع بعد: $files. ستبقى محفوظة على هذا الهاتف، ويُستكمل رفعها عندما تسجّل الدخول بحسابك مرة أخرى. هل تريد تسجيل الخروج؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'تسجيل الخروج',
              style: TextStyle(
                color: AppColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isLoggingOut = true);
    await AuthService.logout();
    if (!mounted) return;
    context.go('/auth');
  }

  @override
  Widget build(BuildContext context) {
    final sync = SyncStatusService();
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('الحساب')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          _header(),
          _section('بيانات العمل', [
            const CompanySetting(),
            if (_salesPerson != null)
              _row(Icons.badge_outlined, 'مسؤول المبيعات', _salesPerson!),
            if (_warehouse != null)
              _row(Icons.local_shipping_outlined, 'مخزن السيارة', _warehouse!),
            _row(
              Icons.account_balance_wallet_outlined,
              'الخزنة',
              'الرصيد وكشف الحركة',
              onTap: () => context.push('/treasury'),
            ),
          ]),
          _section('المواعيد والتنبيهات', [
            _row(
              Icons.event_available_rounded,
              'مواعيد الاستحقاق في التقويم',
              switch (_reminders) {
                null => '',
                DueReminders(auto: true) => 'مفعّلة | ${_reminders!.label}',
                _ => 'غير مفعّلة. اضغط لاختيار الأيام والوقت',
              },
              onTap: _chooseReminders,
            ),
            _row(
              Icons.calendar_month_outlined,
              'فواتير المستحقات',
              'الفواتير المتأخرة والقادمة',
              onTap: () => context.push('/due-invoices'),
            ),
            _row(
              Icons.notifications_none_rounded,
              'الإشعارات',
              'إشعارات العمل والموافقات',
              onTap: () => context.push('/notifications'),
            ),
          ]),
          _section('العمل دون اتصال', [
            ListenableBuilder(
              listenable: sync,
              builder: (context, _) => _row(
                sync.isOnline
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_rounded,
                'العمليات المحفوظة',
                sync.pendingCount > 0
                    ? 'بانتظار الإرسال: ${sync.pendingCount}'
                    : sync.isOnline
                    ? 'تم إرسال جميع العمليات'
                    : 'لا يوجد اتصال. ستُرسل العمليات تلقائيًا عند عودته',
                onTap: () => context.push('/sync-queue'),
              ),
            ),
            const BatteryTile(),
          ]),
          _section('الأمان', [
            _switch(
              Icons.fingerprint_rounded,
              'الدخول بالبصمة',
              _biometricSupported
                  ? 'تُطلب البصمة عند فتح التطبيق'
                  : 'البصمة غير متاحة أو غير مفعّلة على هذا الهاتف',
              _biometricEnabled,
              !_biometricSupported || _loadingBiometricSetting
                  ? null
                  : _toggleBiometric,
            ),
            _switch(
              Icons.pin_outlined,
              'الدخول بالرقم السري',
              'رقم من 4 أرقام يعمل حتى عند انقطاع الاتصال',
              _pinEnabled,
              _togglePin,
            ),
            if (_pinEnabled)
              _row(
                Icons.password_rounded,
                'تغيير الرقم السري',
                'اختيار رقم سري جديد',
                onTap: () => _togglePin(true),
              ),
          ]),
          _section('عن التطبيق', [
            _row(
              Icons.privacy_tip_outlined,
              'سياسة الخصوصية',
              'كيفية استخدام بياناتك وحمايتها',
              onTap: () => context.push('/privacy-policy'),
            ),
            _row(
              Icons.star_outline_rounded,
              'تقييم التطبيق',
              'فتح صفحة التطبيق على Google Play',
              onTap: _rate,
            ),
            _row(Icons.info_outline_rounded, 'إصدار التطبيق', appVersion),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.danger,
                backgroundColor: AppColors.white,
                side: const BorderSide(color: AppColors.danger),
                minimumSize: const Size.fromHeight(54),
              ),
              onPressed: _isLoggingOut ? null : _confirmLogout,
              icon: _isLoggingOut
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    )
                  : const Icon(Icons.logout_rounded),
              label: const Text('تسجيل الخروج'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _rate() async {
    try {
      await const AppUpdates().openStore();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('تعذّر فتح Google Play.')));
    }
  }

  Widget _header() {
    final photo = _photo;
    final position = _position;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          Semantics(
            label: 'الصورة الشخصية',
            image: true,
            button: photo != null,
            excludeSemantics: true,
            child: GestureDetector(
              onTap: photo == null
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => Dialog(
                        clipBehavior: Clip.antiAlias,
                        child: Image.memory(photo, fit: BoxFit.contain),
                      ),
                    ),
              child: Container(
                width: 104,
                height: 104,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.accent.withValues(alpha: 0.10),
                  border: Border.all(color: AppColors.accent, width: 2.5),
                  image: photo == null
                      ? null
                      : DecorationImage(
                          image: MemoryImage(photo),
                          fit: BoxFit.cover,
                        ),
                ),
                child: photo != null
                    ? null
                    : _name.isEmpty
                    ? Icon(
                        Icons.person_rounded,
                        size: 52,
                        color: AppColors.accentInk,
                      )
                    : Text(
                        _name.characters.first,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: AppColors.accentInk,
                          fontSize: 44,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _name.isEmpty ? 'المستخدم' : _name,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
          if (_email.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _email,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: const TextStyle(color: AppColors.midGray, fontSize: 14),
            ),
          ],
          if (position != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                position,
                style: TextStyle(
                  color: AppColors.accentInk,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ),
        Material(
          color: AppColors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.card),
            side: const BorderSide(color: Color(0xFFEAEAEA)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: rows),
        ),
      ],
    ),
  );

  static const _title = TextStyle(fontWeight: FontWeight.w700, fontSize: 15);
  static const _detail = TextStyle(color: AppColors.midGray, fontSize: 13);

  Widget _row(
    IconData icon,
    String title,
    String detail, {
    VoidCallback? onTap,
  }) => ListTile(
    leading: Icon(icon, color: AppColors.accentInk),
    title: Text(title, style: _title),
    subtitle: Text(detail, style: _detail),
    trailing: onTap == null ? null : const Icon(Icons.chevron_right_rounded),
    onTap: onTap,
  );

  Widget _switch(
    IconData icon,
    String title,
    String detail,
    bool value,
    ValueChanged<bool>? onChanged,
  ) => SwitchListTile(
    value: value,
    onChanged: onChanged,
    secondary: Icon(icon, color: AppColors.accentInk),
    title: Text(title, style: _title),
    subtitle: Text(detail, style: _detail),
  );
}
