import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import 'drawing_loop.dart';

/// What Google Play says and does about a newer version.
class AppUpdates {
  const AppUpdates();

  /// False as well when it cannot be known: no connection, or a copy that did
  /// not come from Google Play. Nobody is locked out on a guess.
  Future<bool> waiting() async {
    if (!Platform.isAndroid) return false;
    try {
      final info = await InAppUpdate.checkForUpdate().timeout(
        const Duration(seconds: 15),
      );
      return info.installStatus == InstallStatus.downloaded ||
          info.updateAvailability == UpdateAvailability.updateAvailable ||
          info.updateAvailability ==
              UpdateAvailability.developerTriggeredUpdateInProgress;
    } catch (_) {
      return false;
    }
  }

  /// True when Google Play took it over, false when the user closed it.
  /// Throws when it cannot be done from inside the app.
  Future<bool> install() async {
    final info = await InAppUpdate.checkForUpdate();
    if (info.installStatus == InstallStatus.downloaded) {
      await InAppUpdate.completeFlexibleUpdate();
      return true;
    }
    if (info.immediateUpdateAllowed) {
      return switch (await InAppUpdate.performImmediateUpdate()) {
        AppUpdateResult.success => true,
        AppUpdateResult.userDeniedUpdate => false,
        AppUpdateResult.inAppUpdateFailed => throw StateError('failed'),
      };
    }
    switch (await InAppUpdate.startFlexibleUpdate()) {
      case AppUpdateResult.success:
        await InAppUpdate.completeFlexibleUpdate();
        return true;
      case AppUpdateResult.userDeniedUpdate:
        return false;
      case AppUpdateResult.inAppUpdateFailed:
        throw StateError('failed');
    }
  }

  Future<void> openStore() => launchUrl(
    Uri.parse(
      'https://play.google.com/store/apps/details?id=com.redtech.redline',
    ),
    mode: LaunchMode.externalApplication,
  );
}

/// Covers the app with the update screen once Google Play has a newer version,
/// until it is installed. What waits to be uploaded stays on the phone and
/// keeps going up meanwhile. A form being filled is left to be finished first.
class UpdateGate extends StatefulWidget {
  const UpdateGate({
    super.key,
    required this.child,
    required this.routes,
    required this.filling,
    this.updates = const AppUpdates(),
  });

  final Widget child;

  /// Tells when another screen opens.
  final Listenable routes;

  /// Whether the open screen is a form.
  final bool Function() filling;
  final AppUpdates updates;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  static const _again = Duration(minutes: 30);
  DateTime? _askedAt;
  bool _waiting = false, _shown = false, _busy = false, _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.routes.addListener(_look);
    unawaited(_ask());
  }

  @override
  void dispose() {
    widget.routes.removeListener(_look);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final asked = _askedAt;
    if (_shown || asked == null || DateTime.now().difference(asked) > _again) {
      unawaited(_ask());
    }
  }

  /// Back does not reach the screens behind.
  @override
  Future<bool> didPopRoute() async => _shown;

  Future<void> _ask() async {
    if (_busy) return;
    _askedAt = DateTime.now();
    final waiting = await widget.updates.waiting();
    // Once known, losing the connection does not take it back.
    if (!mounted || !waiting) return;
    _waiting = true;
    _look();
  }

  void _look() {
    if (!_waiting || _shown || !mounted) return;
    // The router tells in the middle of a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _shown || widget.filling()) return;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _shown = true);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _install() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    var failed = false;
    try {
      await widget.updates.install();
    } catch (_) {
      failed = true;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _failed = failed;
      });
    }
  }

  Future<void> _store() async {
    try {
      await widget.updates.openStore();
    } catch (_) {
      // No browser and no store: nothing more can be opened from here.
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Kept as it is behind, but neither seen, touched nor read aloud.
      Offstage(
        offstage: _shown,
        child: TickerMode(enabled: !_shown, child: widget.child),
      ),
      if (_shown)
        UpdateScreen(
          busy: _busy,
          failed: _failed,
          onUpdate: _install,
          onStore: _store,
        ),
    ],
  );
}

class UpdateScreen extends StatelessWidget {
  const UpdateScreen({
    super.key,
    required this.busy,
    required this.failed,
    required this.onUpdate,
    required this.onStore,
  });

  final bool busy, failed;
  final VoidCallback onUpdate, onStore;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.white,
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, room) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: room.maxHeight),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DrawingLoop(
                    height: 250,
                    painter: (t, beat) => UpdatePainter(t, beat),
                  ),
                  const SizedBox(height: 28),
                  const Text(
                    'يتوفر إصدار جديد من التطبيق',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'يُرجى تحديث التطبيق لمتابعة العمل. '
                    'العمليات المحفوظة على هاتفك لن تُفقد.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.7,
                      color: AppColors.midGray,
                    ),
                  ),
                  const SizedBox(height: 28),
                  ElevatedButton(
                    onPressed: busy ? null : onUpdate,
                    child: busy
                        ? const SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.4),
                          )
                        : const Text('تحديث'),
                  ),
                  if (failed) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'تعذر التحديث من داخل التطبيق. '
                      'تأكد من الاتصال بالإنترنت ومن وجود مساحة كافية، '
                      'أو حدّثه من المتجر.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.6,
                        color: AppColors.danger,
                      ),
                    ),
                    TextButton(
                      onPressed: onStore,
                      child: const Text('فتح متجر Google Play'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A phone taking the new version in: the arrow keeps falling into it, its bar
/// fills, and the gears behind it turn.
class UpdatePainter extends CustomPainter {
  const UpdatePainter(this.t, this.beat);

  final double t, beat;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 220.0, height = 200.0;
    final scale = math.min(size.width / width, size.height / height);
    canvas
      ..translate(
        (size.width - width * scale) / 2,
        (size.height - height * scale) / 2,
      )
      ..scale(scale);
    final accent = AppColors.accentInk;
    final pale = Color.lerp(AppColors.white, accent, 0.12)!;

    void draw(
      Path path, {
      double from = 0,
      double to = 0.7,
      Color color = AppColors.black,
      Color? inside,
      double thick = 3.5,
    }) {
      final part = ((t - from) / (to - from)).clamp(0.0, 1.0);
      if (part == 0) return;
      if (inside != null) {
        canvas.drawPath(
          path,
          Paint()..color = inside.withValues(alpha: inside.a * part),
        );
      }
      for (final metric in path.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * part),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = thick
            ..color = color,
        );
      }
    }

    void gear(Offset at, double radius, double turn, double from) {
      const teeth = 8;
      final path = Path();
      for (var i = 0; i < teeth * 4; i++) {
        final angle = turn + i * 2 * math.pi / (teeth * 4);
        final r = i % 4 < 2 ? radius : radius * 0.78;
        final point = at + Offset(math.cos(angle), math.sin(angle)) * r;
        i == 0
            ? path.moveTo(point.dx, point.dy)
            : path.lineTo(point.dx, point.dy);
      }
      path.close();
      draw(path, from: from, inside: pale, color: accent, thick: 3);
      draw(
        Path()..addOval(Rect.fromCircle(center: at, radius: radius * 0.32)),
        from: from + 0.1,
        inside: AppColors.white,
        color: accent,
        thick: 3,
      );
    }

    canvas.drawOval(
      const Rect.fromLTWH(30, 182, 160, 14),
      Paint()..color = AppColors.lightGray,
    );
    // A whole number of teeth in a round, so it ends where it began.
    final turn = beat * 2 * math.pi;
    gear(const Offset(48, 74), 25, turn / 2, 0.1);
    gear(const Offset(174, 128), 21, -turn / 2, 0.2);

    RRect box(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
    draw(
      Path()..addRRect(box(70, 18, 80, 168, 16)),
      to: 0.5,
      inside: AppColors.white,
      thick: 4,
    );
    draw(
      Path()
        ..moveTo(101, 29)
        ..lineTo(119, 29),
      from: 0.3,
      to: 0.5,
    );

    final ready = ((t - 0.6) / 0.4).clamp(0.0, 1.0);
    if (ready > 0) {
      // Four falls in a round.
      final fall = (beat * 4) % 1;
      final y = 38 + 46 * Curves.easeIn.transform(fall);
      final seen = ready * math.sin(fall * math.pi);
      final arrow = Path()
        ..moveTo(110, y)
        ..lineTo(110, y + 30)
        ..moveTo(97, y + 18)
        ..lineTo(110, y + 31)
        ..lineTo(123, y + 18);
      canvas.drawPath(
        arrow,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 7
          ..color = accent.withValues(alpha: seen),
      );
    }
    // The tray it falls into.
    draw(
      Path()
        ..moveTo(86, 112)
        ..lineTo(86, 126)
        ..lineTo(134, 126)
        ..lineTo(134, 112),
      from: 0.3,
      thick: 5,
    );
    if (ready > 0) {
      canvas.drawRRect(
        box(84, 148, 52, 9, 4.5),
        Paint()..color = pale.withValues(alpha: ready),
      );
      final full = Curves.easeInOut.transform((beat / 0.85).clamp(0.0, 1.0));
      canvas.drawRRect(
        box(84, 148, math.max(9, 52 * full), 9, 4.5),
        Paint()..color = accent.withValues(alpha: ready),
      );
    }
    for (final (i, (x, y, r)) in const [
      (176.0, 44.0, 7.0),
      (36.0, 132.0, 5.5),
      (162.0, 74.0, 4.5),
    ].indexed) {
      final glow = r * (1 + 0.3 * math.sin((beat * 3 + i / 3) * 2 * math.pi));
      draw(
        Path()
          ..moveTo(x - glow, y)
          ..lineTo(x + glow, y)
          ..moveTo(x, y - glow)
          ..lineTo(x, y + glow),
        from: 0.5,
        to: 0.8,
        color: accent,
        thick: 3,
      );
    }
  }

  @override
  bool shouldRepaint(UpdatePainter old) => old.t != t || old.beat != beat;
}
