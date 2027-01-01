import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_parsing/path_parsing.dart';

import '../theme/app_theme.dart';
import 'home_icon_parts.dart';
import 'replay.dart';

/// One drawing of the home family: all of them share the same angle, stroke
/// and three shades of one colour. Each does what it stands for when it
/// appears, and again every few seconds: the van drives off and comes back,
/// the pin lands, the coins pile up.
class HomeIcon extends StatelessWidget {
  const HomeIcon(
    this.name, {
    super.key,
    this.size = 40,
    this.ink,
    this.paper = AppColors.white,
    required this.behind,
    this.turn = 0,
  });

  final String name;
  final double size;

  /// The lines and shades; the company colour when null.
  final Color? ink;

  /// The lit faces.
  final Color paper;

  /// What the drawing stands on, seen around its small badge.
  final Color behind;

  /// Its place among the others: they move one after another.
  final int turn;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: Replay(
        delay: Duration(milliseconds: 150 + 70 * turn),
        rest: const Duration(milliseconds: 5500),
        // The first time, it arrives.
        enterAt: name == 'vehicles' ? _vanAway : 0,
        builder: (play, first) => CustomPaint(
          size: Size.square(size),
          painter: _IconPainter(this, ink ?? AppColors.accentInk, play, first),
        ),
      ),
    ),
  );
}

/// When the van is out of sight.
const _vanAway = 0.42;

/// Where a group of the drawing is at a moment. At 0 and at 1 it is in place.
class PartMotion {
  const PartMotion({
    this.dx = 0,
    this.dy = 0,
    this.turn = 0,
    this.scale = 1,
    this.drawn = 1,
  });

  final double dx, dy, turn, scale;

  /// How much of its lines is drawn, 0 to 1.
  final double drawn;

  static const rest = PartMotion();

  static double _in(double t, double from, double to) =>
      ((t - from) / (to - from)).clamp(0.0, 1.0);

  static double _hop(double t, double from, double to) =>
      math.sin(_in(t, from, to) * math.pi);

  /// Lifted, then let fall at [land]: 1 when high, 0 in place.
  static double _drop(double t, double land) => t < land
      ? Curves.easeOut.transform(_in(t, 0, 0.22))
      : 1 - Curves.bounceOut.transform(_in(t, land, land + 0.4));

  /// Wiped, then written again over [from]..[to].
  static double _write(double t, double from, double to) => t < from
      ? 1 - _in(t, 0, 0.1)
      : Curves.easeInOut.transform(_in(t, from, to));

  static PartMotion of(String icon, String group, double t) {
    if (t <= 0 || t >= 1) {
      return group == 'wind' ? const PartMotion(drawn: 0) : rest;
    }
    if (group.startsWith('stack')) {
      final n = int.parse(group.substring(5));
      return PartMotion(dy: -(5.0 + 5 * n) * _drop(t, 0.26 + 0.16 * n));
    }
    if (group.startsWith('line')) {
      final n = int.parse(group.substring(4));
      return PartMotion(drawn: _write(t, 0.14 + 0.2 * n, 0.34 + 0.2 * n));
    }
    final whole = Curves.easeInOutCubic.transform(t) * 2 * math.pi;
    switch ((icon, group)) {
      case ('order', 'item'):
        return PartMotion(dy: -20 * _drop(t, 0.35));
      case ('vehicles', 'van' || 'wind'):
        final leaving = t < _vanAway;
        final far = leaving
            ? 62 * Curves.easeInCubic.transform(t / _vanAway)
            : -62 * (1 - Curves.easeOutCubic.transform(_in(t, _vanAway, 0.9)));
        // It rocks back once as it stops.
        final stop = 1.6 * math.sin(_in(t, 0.8, 1) * 2 * math.pi);
        final along = far + (leaving ? 0 : stop);
        return PartMotion(
          dx: along * 0.866,
          dy: along * 0.5 + 0.5 * math.sin(t * 60) * (far.abs() > 1 ? 1 : 0),
          drawn: group == 'wind' ? (far.abs() / 20).clamp(0.0, 1.0) : 1,
        );
      case (_, 'pin'):
        return PartMotion(dy: -13 * _drop(t, 0.35));
      case (_, 'horn'):
        return PartMotion(
          turn: 0.12 * math.sin(t * 8 * math.pi) * math.sin(t * math.pi),
        );
      case (_, 'waves'):
        // Three calls.
        return PartMotion(drawn: t > 0.9 ? 1 : (t / 0.3) % 1);
      case (_, 'pen'):
        // Over each line as it is written, then back.
        if (t > 0.8) {
          final back = 1 - Curves.easeInOut.transform(_in(t, 0.8, 1));
          return PartMotion(dx: -9 * back, dy: 6 * back);
        }
        final go = _in(t, 0, 0.14), stroke = (_in(t, 0.14, 0.74) * 3) % 1;
        return PartMotion(
          dx: (-16 + 11 * stroke) * go + 2 * _in(t, 0.14, 0.8),
          dy: (-6 + 6 * stroke) * go + 6 * _in(t, 0.14, 0.8),
        );
      case (_, 'one'):
        return PartMotion(dy: -4 * _hop(t, 0.1, 0.45));
      case (_, 'two'):
        return PartMotion(dy: -4 * _hop(t, 0.3, 0.65));
      case (_, 'three'):
        return PartMotion(dy: -4 * _hop(t, 0.5, 0.85));
      case (_, 'box'):
        return PartMotion(dy: -5 * _hop(t, 0.05, 0.4) - 2 * _hop(t, 0.4, 0.6));
      case (_, 'dial'):
        return PartMotion(turn: whole);
      case (_, 'around'):
        return PartMotion(turn: whole);
      case (_, 'badge'):
        return PartMotion(scale: 1 + 0.16 * _hop(t, 0.6, 0.95));
      case ('dues', 'mark'):
        return PartMotion(turn: whole);
      case ('approvals', 'mark'):
        return PartMotion(drawn: _write(t, 0.7, 0.95));
      case ('invoice' || 'new-customer', 'mark'):
        return PartMotion(
          turn: math.pi * Curves.easeInOutBack.transform(_in(t, 0.5, 0.95)),
        );
      case ('expense', 'mark'):
        return PartMotion(dy: -2.2 * math.sin(t * 6 * math.pi).abs());
      case ('collect' || 'material', 'mark'):
        return PartMotion(dy: 2.2 * math.sin(t * 6 * math.pi).abs());
    }
    return rest;
  }
}

class _ToPath implements PathProxy {
  final path = Path();

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
  @override
  void lineTo(double x, double y) => path.lineTo(x, y);
  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);
  @override
  void close() => path.close();
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.icon, this.ink, this.play, this.first)
    : super(repaint: play);

  final HomeIcon icon;
  final Color ink;
  final Animation<double> play;
  final bool first;

  static final _paths = <String, List<Path>>{};

  static List<Path> _of(String name) => _paths[name] ??= [
    for (final part in homeIconParts[name]!)
      () {
        final to = _ToPath();
        writeSvgPathDataToPath(part.path, to);
        return to.path;
      }(),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = play.value;
    canvas.scale(size.width / 64);
    if (first && icon.name != 'vehicles') {
      final shown = Curves.easeOutBack.transform((t / 0.25).clamp(0.0, 1.0));
      if (shown <= 0) return;
      canvas
        ..translate(32, 32)
        ..scale(shown)
        ..translate(-32, -32);
    }
    final parts = homeIconParts[icon.name]!, paths = _of(icon.name);
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      final at = PartMotion.of(icon.name, part.group, t);
      if (at.drawn <= 0) continue;
      canvas
        ..save()
        ..translate(part.x + at.dx, part.y + at.dy)
        ..rotate(at.turn)
        ..scale(at.scale)
        ..translate(-part.x, -part.y);
      _draw(canvas, part, paths[i], at.drawn);
      canvas.restore();
    }
  }

  void _draw(Canvas canvas, IconPart part, Path path, double drawn) {
    Paint stroke(Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = part.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    void line(Color color) {
      if (drawn >= 1) {
        canvas.drawPath(path, stroke(color));
        return;
      }
      for (final metric in path.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * drawn),
          stroke(color),
        );
      }
    }

    switch (part.kind) {
      case PartKind.face:
        canvas
          ..drawPath(path, Paint()..color = icon.paper)
          ..drawPath(path, Paint()..color = ink.withValues(alpha: part.shade));
        line(ink);
      case PartKind.line:
        line(ink);
      case PartKind.solid:
        canvas.drawPath(path, Paint()..color = ink);
      case PartKind.mark:
        line(icon.paper);
      case PartKind.gap:
        canvas.drawPath(path, Paint()..color = icon.behind);
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.ink != ink ||
      old.first != first ||
      old.play != play ||
      old.icon.name != icon.name ||
      old.icon.paper != icon.paper ||
      old.icon.behind != icon.behind;
}
