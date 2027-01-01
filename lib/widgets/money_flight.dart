import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// A banknote is drawn, folds into a paper plane and flies off, all in a
/// moment and over whatever is open. It takes no touches, so the user goes on
/// with the screen below without waiting for it.
class MoneyFlight extends StatefulWidget {
  const MoneyFlight({required this.text, this.onDone, super.key});

  final String text;
  final VoidCallback? onDone;

  static const duration = Duration(milliseconds: 1300);

  static void show(BuildContext context, String text) {
    HapticFeedback.mediumImpact();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => MoneyFlight(text: text, onDone: () => entry.remove()),
    );
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  @override
  State<MoneyFlight> createState() => _MoneyFlightState();
}

class _MoneyFlightState extends State<MoneyFlight>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    duration: MoneyFlight.duration,
    // Shown even where the phone is set to remove animations; see [build].
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    _time.forward().whenComplete(() => widget.onDone?.call());
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      child: Center(
        child: FadeTransition(
          opacity: TweenSequence([
            TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 6),
            TweenSequenceItem(tween: ConstantTween(1.0), weight: 80),
            TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 14),
          ]).animate(_time),
          child: Material(
            color: AppColors.white,
            elevation: 12,
            shadowColor: const Color(0x55000000),
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedBuilder(
                    animation: _time,
                    builder: (_, _) => CustomPaint(
                      size: const Size(220, 120),
                      painter: MoneyFlightPainter(still ? 0.36 : _time.value),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.text,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.black,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [t] from 0 to 1: the pen draws, the note folds, the plane leaves.
@visibleForTesting
class MoneyFlightPainter extends CustomPainter {
  const MoneyFlightPainter(this.t);

  final double t;

  // The corners of the note, and where folding takes each of them.
  static const _note = [
    Offset(45, 28),
    Offset(175, 28),
    Offset(175, 96),
    Offset(45, 96),
  ];
  static const _plane = [
    Offset(52, 52),
    Offset(168, 22),
    Offset(122, 104),
    Offset(104, 74),
  ];

  static double _part(double t, double from, double to, [Curve? curve]) =>
      (curve ?? Curves.easeInOut).transform(
        ((t - from) / (to - from)).clamp(0.0, 1.0),
      );

  /// As much of [path] as the pen has reached.
  static void _draw(Canvas canvas, Path path, double reached, Paint pen) {
    if (reached <= 0) return;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * reached), pen);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = AppColors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final drawn = _part(t, 0, 0.30);
    final details = _part(t, 0.14, 0.38);
    final colour = _part(t, 0.24, 0.40);
    final fold = _part(t, 0.42, 0.58);
    final away = _part(t, 0.60, 1, Curves.easeInCubic);

    // The trail stays behind the plane.
    if (away > 0) {
      final trail = Path()
        ..moveTo(190, 112)
        ..quadraticBezierTo(140, 118, 112 - 150 * away, 78 - 70 * away);
      final dots = Paint()
        ..color = AppColors.midGray.withValues(alpha: 0.7 * (1 - away * 0.6))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (final metric in trail.computeMetrics()) {
        for (var at = 0.0; at < metric.length; at += 11) {
          canvas.drawPath(metric.extractPath(at, at + 5), dots);
        }
      }
    }

    canvas.save();
    // Forward is to the left, as the app is read.
    canvas.translate(size.width, 0);
    canvas.scale(-1, 1);
    canvas.translate(200 * away, -110 * away);
    canvas.translate(110, 62);
    canvas.rotate(-0.16 * sin(away * pi));
    canvas.scale(1 - 0.35 * away);
    canvas.translate(-110, -62);

    final corners = [
      for (var i = 0; i < 4; i++) Offset.lerp(_note[i], _plane[i], fold)!,
    ];
    final outline = Path()..addPolygon(corners, true);
    canvas.drawPath(
      outline,
      Paint()
        ..color = Color.lerp(
          AppColors.success.withValues(alpha: 0),
          Color.lerp(AppColors.success, AppColors.white, 0.78),
          colour,
        )!,
    );
    if (fold > 0.5) {
      // The side of the plane in shade.
      canvas.drawPath(
        Path()..addPolygon([corners[1], corners[2], corners[3]], true),
        Paint()
          ..color = AppColors.success.withValues(
            alpha: 0.45 * (fold - 0.5) * 2,
          ),
      );
    }
    _draw(canvas, outline, drawn, pen);

    // What is printed on the note goes as it folds.
    final print = (1 - fold * 2).clamp(0.0, 1.0);
    if (print > 0) {
      final ink = Paint()
        ..color = AppColors.success.withValues(alpha: print)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      _draw(
        canvas,
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(110, 62), radius: 17)),
        details,
        ink,
      );
      _draw(
        canvas,
        Path()
          // Mirrored with the rest.
          ..moveTo(118, 62)
          ..lineTo(112, 69)
          ..lineTo(101, 55),
        _part(t, 0.24, 0.40),
        ink,
      );
      for (final x in [59.0, 145.0]) {
        for (final y in [44.0, 80.0]) {
          _draw(
            canvas,
            Path()
              ..moveTo(x, y)
              ..lineTo(x + 16, y),
            details,
            ink,
          );
        }
      }
    }
    _draw(
      canvas,
      Path()
        ..moveTo(corners[1].dx, corners[1].dy)
        ..lineTo(corners[3].dx, corners[3].dy),
      _part(t, 0.50, 0.60),
      pen,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(MoneyFlightPainter oldDelegate) => oldDelegate.t != t;
}
