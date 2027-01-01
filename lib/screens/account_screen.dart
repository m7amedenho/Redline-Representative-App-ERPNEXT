import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';

import '../widgets/battery_card.dart';
import '../widgets/company_setting.dart';
import '../utils/companies.dart';
import '../services/auth_service.dart';
import '../services/calendar_service.dart';
import '../local_db/app_database.dart';
import '../local_db/sync_job_type.dart';
import '../theme/app_theme.dart';
import '../utils/due_reminders.dart';
import '../widgets/pin_pad.dart';
import '../widgets/reminder_sheet.dart';

/// Account screen — real logout flow, plus the biometric-lock preference
/// that gates whether the fingerprint option shows up on the login screen
/// (see AuthScreen). Real profile data (name, role, photo) is Home's job,
/// once `AuthService.me()` is wired into the UI there.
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

  @override
  void initState() {
    super.initState();
    Companies.instance.refresh();
    _loadBiometricSetting();
    CalendarService.reminders().then((saved) {
      if (mounted) setState(() => _reminders = saved);
    });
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
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('الحساب')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.card),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      color: AppColors.black,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.person_rounded,
                      color: AppColors.white,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      'حسابك مسجّل دخول حاليًا',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const CompanySetting(),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'الأمان',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.card),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SwitchListTile(
                value: _biometricEnabled,
                onChanged: (!_biometricSupported || _loadingBiometricSetting)
                    ? null
                    : _toggleBiometric,
                activeThumbColor: AppColors.accent,
                title: const Text(
                  'قفل الدخول بالبصمة',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  _biometricSupported
                      ? 'يطلب تأكيد بصمتك عند فتح التطبيق'
                      : 'الجهاز لا يدعم البصمة أو لم يتم تفعيلها في إعدادات الجهاز',
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
                secondary: Icon(
                  Icons.fingerprint_rounded,
                  color: AppColors.accent,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.card),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                children: [
                  SwitchListTile(
                    value: _pinEnabled,
                    onChanged: _togglePin,
                    activeThumbColor: AppColors.accent,
                    title: const Text(
                      'الدخول بالرقم السري (PIN)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: const Text(
                      'رقم من 4 أرقام يعمل حتى عند انقطاع الخادم أو الإنترنت',
                      style: TextStyle(color: AppColors.midGray, fontSize: 12),
                    ),
                    secondary: Icon(Icons.pin_rounded, color: AppColors.accent),
                  ),
                  if (_pinEnabled)
                    ListTile(
                      leading: const SizedBox(width: 24),
                      title: const Text(
                        'تغيير الرقم السري',
                        style: TextStyle(fontSize: 13.5),
                      ),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () => _togglePin(true),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'التنبيهات',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 8),
            Material(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(AppRadius.card),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(
                  Icons.event_available_rounded,
                  color: AppColors.accent,
                ),
                title: const Text(
                  'تنبيهات الاستحقاق',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  _reminders == null
                      ? ''
                      : _reminders!.auto
                      ? 'جميع الفواتير: ${_reminders!.label}'
                      : 'غير مفعّلة. اختر الأيام والوقت المناسبين لك',
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
                trailing: const Icon(Icons.chevron_left_rounded),
                onTap: _chooseReminders,
              ),
            ),
            const BatteryTile(),
            const SizedBox(height: 24),
            Container(
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text(
                  'سياسة الخصوصية',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('كيفية استخدام وحماية بياناتك'),
                trailing: const Icon(Icons.chevron_left_rounded),
                onTap: () => context.push('/privacy-policy'),
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _isLoggingOut ? null : _confirmLogout,
              icon: _isLoggingOut
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.white,
                      ),
                    )
                  : const Icon(Icons.logout_rounded),
              label: const Text('تسجيل الخروج'),
            ),
          ],
        ),
      ),
    );
  }
}
