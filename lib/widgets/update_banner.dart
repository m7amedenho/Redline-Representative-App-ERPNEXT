import 'dart:io';

import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';

import '../theme/app_theme.dart';

/// Small "new version available" banner backed by Google Play's in-app
/// update API. Only works for installs that came from Google Play; for a
/// side-loaded APK, offline, or any Play error it stays hidden silently.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key});

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

enum _State { hidden, available, downloading, readyToInstall }

class _UpdateBannerState extends State<UpdateBanner> {
  // Checked once per app run, not on every Home rebuild.
  static bool _checked = false;
  static AppUpdateInfo? _info;
  static bool _dismissed = false;

  _State _state = _State.hidden;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    if (!Platform.isAndroid || _dismissed) return;
    try {
      if (!_checked) {
        _checked = true;
        _info = await InAppUpdate.checkForUpdate();
      }
      final info = _info;
      if (!mounted || info == null) return;
      if (info.installStatus == InstallStatus.downloaded) {
        setState(() => _state = _State.readyToInstall);
      } else if (info.updateAvailability ==
          UpdateAvailability.updateAvailable) {
        setState(() => _state = _State.available);
      }
    } catch (_) {
      // Not installed from Play, no Play services, or offline.
    }
  }

  Future<void> _update() async {
    final info = _info;
    if (info == null) return;
    try {
      if (info.flexibleUpdateAllowed) {
        setState(() => _state = _State.downloading);
        final result = await InAppUpdate.startFlexibleUpdate();
        if (!mounted) return;
        if (result == AppUpdateResult.success) {
          setState(() => _state = _State.readyToInstall);
        } else {
          setState(() => _state = _State.available);
        }
      } else if (info.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
      }
    } catch (_) {
      if (mounted) setState(() => _state = _State.available);
    }
  }

  Future<void> _install() async {
    try {
      await InAppUpdate.completeFlexibleUpdate();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_state == _State.hidden) return const SizedBox.shrink();
    final ready = _state == _State.readyToInstall;
    final downloading = _state == _State.downloading;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: AppColors.black,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.system_update_rounded,
                color: AppColors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ready ? 'التحديث جاهز للتثبيت' : 'يوجد تحديث جديد',
                    style: const TextStyle(
                      color: AppColors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    ready
                        ? 'اضغط تثبيت لإعادة تشغيل التطبيق بالإصدار الجديد'
                        : downloading
                        ? 'جاري تنزيل التحديث...'
                        : 'حدّث التطبيق للحصول على آخر المزايا والإصلاحات',
                    style: TextStyle(
                      color: AppColors.white.withValues(alpha: 0.75),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (downloading)
              const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.white,
                  ),
                ),
              )
            else ...[
              TextButton(
                onPressed: ready ? _install : _update,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.white,
                  backgroundColor: AppColors.accent,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(ready ? 'تثبيت' : 'تحديث'),
              ),
              if (!ready)
                IconButton(
                  tooltip: 'لاحقًا',
                  onPressed: () {
                    _dismissed = true;
                    setState(() => _state = _State.hidden);
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    color: AppColors.white.withValues(alpha: 0.6),
                    size: 20,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
