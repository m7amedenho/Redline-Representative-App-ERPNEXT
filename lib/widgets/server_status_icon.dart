import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/sync_status_service.dart';
import '../theme/app_theme.dart';
import 'home_header.dart';

/// A small cloud icon next to the notification bell — same size/circle
/// treatment, same "badge with a count" language — showing whether THIS
/// device can currently reach the ERPNext server, not whether the phone
/// has a network signal (a phone can show full bars on a dead SIM or a
/// captive portal and still not reach the site). Tapping it opens the
/// sync queue so a rep can see exactly what's pending.
///
/// Replaces the old always-on banner across every screen — a small,
/// glanceable icon in one place instead of pushing content down
/// everywhere.
class ServerStatusIcon extends StatelessWidget {
  const ServerStatusIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final status = SyncStatusService();
    return ListenableBuilder(
      listenable: status,
      builder: (context, _) {
        final online = status.isOnline;
        final pending = status.pendingCount;
        return HeaderButton(
          icon: online ? Icons.cloud_done_outlined : Icons.cloud_off_rounded,
          iconColor: online
              ? null
              : HeaderColors.of(AppColors.accent).isDark
              ? const Color(0xFFFFC56B)
              : AppColors.warning,
          label: online
              ? (pending > 0
                    ? 'متصل بالخادم، $pending عملية بانتظار الإرسال'
                    : 'متصل بالخادم')
              : 'غير متصل بالخادم',
          count: pending,
          onTap: () => context.push('/sync-queue'),
        );
      },
    );
  }
}
