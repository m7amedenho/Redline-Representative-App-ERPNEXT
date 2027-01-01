import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:redline_notices/redline_notices.dart';

import '../services/secure_store.dart';
import '../theme/app_theme.dart';

/// Asks the user to let the app work while it is closed, without which the
/// phone may hold up the sending of what was saved (`BackgroundUploads`).
///
/// It leads to the app's page in the phone's settings. Android's own one-tap
/// question needs a permission that Google Play allows few kinds of apps.
abstract final class BatteryRequest {
  static const _askedKey = 'red_erp_battery_asked';
  static const _again = Duration(days: 7);

  @visibleForTesting
  static SecureStore store = const RealSecureStore();
  @visibleForTesting
  static bool onAndroid = Platform.isAndroid;

  static bool _open = false;

  /// Whether the phone leaves the app alone; true also where it cannot be
  /// known, for there is nothing to ask for then.
  static Future<bool> isFree() async {
    if (!onAndroid) return true;
    try {
      return await RedlineNotices.batteryUnrestricted();
    } catch (_) {
      return true;
    }
  }

  /// At the first opening, then once a week as long as it is not done.
  static Future<void> askWhenDue(BuildContext context) async {
    if (!onAndroid || _open || await isFree()) return;
    DateTime? asked;
    try {
      asked = DateTime.tryParse(await store.read(_askedKey) ?? '');
    } catch (_) {}
    if (asked != null && DateTime.now().difference(asked) < _again) return;
    // Not over another screen that was opened meanwhile.
    if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    await show(context);
    try {
      await store.write(_askedKey, DateTime.now().toIso8601String());
    } catch (_) {}
  }

  static Future<void> show(BuildContext context) async {
    if (_open) return;
    _open = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => const BatteryCard(),
      );
    } finally {
      _open = false;
    }
  }
}

class BatteryCard extends StatefulWidget {
  const BatteryCard({super.key});

  @override
  State<BatteryCard> createState() => _BatteryCardState();
}

class _BatteryCardState extends State<BatteryCard> {
  bool _tried = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Back from the settings: closes by itself once it is done.
  Future<void> _check() async {
    if (!_tried || !await BatteryRequest.isFree() || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('تم التفعيل. ستُرسل عملياتك حتى والتطبيق مغلق.'),
      ),
    );
  }

  Future<void> _settings() async {
    _tried = true;
    try {
      await RedlineNotices.openAppSettings();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('تعذر فتح الإعدادات. افتحها من إعدادات الهاتف.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: AppColors.white,
    insetPadding: const EdgeInsets.all(20),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(
              Icons.battery_charging_full_rounded,
              size: 72,
              color: AppColors.accent,
            ),
            const SizedBox(height: 12),
            const Text(
              'السماح بالعمل في الخلفية',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'ليُرسل التطبيق ما سجّلته أثناء انقطاع الخادم حتى وهو مغلق، '
              'اجعل استخدام البطارية «غير مقيّد».',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.7),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.lightGray,
                borderRadius: BorderRadius.circular(AppRadius.field),
              ),
              child: Column(
                children: [
                  _step('1', 'اضغط «فتح الإعدادات».'),
                  _step('2', 'اختر «البطارية» أو «استخدام البطارية».'),
                  _step(
                    '3',
                    'اختر «غير مقيّد» أو «بدون قيود»، ثم عُد إلى هنا.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.black,
                foregroundColor: AppColors.white,
              ),
              onPressed: _settings,
              child: const Text('فتح الإعدادات'),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('لاحقًا'),
            ),
          ],
        ),
      ),
    ),
  );

  static Widget _step(String number, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$number.',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 13, height: 1.6)),
        ),
      ],
    ),
  );
}

/// The same from the account screen, with how it stands now.
class BatteryTile extends StatefulWidget {
  const BatteryTile({super.key});

  @override
  State<BatteryTile> createState() => _BatteryTileState();
}

class _BatteryTileState extends State<BatteryTile> {
  bool? _free;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final free = await BatteryRequest.isFree();
    if (mounted) setState(() => _free = free);
  }

  @override
  Widget build(BuildContext context) {
    if (!BatteryRequest.onAndroid) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(
            Icons.battery_charging_full_rounded,
            color: AppColors.accent,
          ),
          title: const Text(
            'العمل في الخلفية',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Text(switch (_free) {
            null => '',
            true => 'مفعّل. تُرسل عملياتك حتى والتطبيق مغلق',
            false => 'غير مفعّل. قد يتأخر الإرسال والتطبيق مغلق',
          }, style: const TextStyle(color: AppColors.midGray, fontSize: 12)),
          trailing: _free == false
              ? const Icon(Icons.chevron_left_rounded)
              : null,
          onTap: _free == false ? () => BatteryRequest.show(context) : null,
        ),
      ),
    );
  }
}
