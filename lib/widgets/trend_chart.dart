import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/home_trend.dart';
import 'replay.dart';

/// The days as a line or bars, the oldest at the right and the last at the
/// left. It draws itself again whenever the numbers change, and its last day
/// beats every few seconds.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.values,
    required this.shape,
    required this.color,
    required this.mark,
  });

  final List<num> values;
  final TrendShape shape;
  final Color color;

  /// The middle of the last day's dot.
  final Color mark;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart>
    with SingleTickerProviderStateMixin {
  late final _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _draw.value = 1;
    } else if (_draw.value == 0) {
      _draw.forward();
    }
  }

  @override
  void didUpdateWidget(TrendChart old) {
    super.didUpdateWidget(old);
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (!listEquals(old.values, widget.values) || old.shape != widget.shape) {
      _draw.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: Replay(
        delay: const Duration(milliseconds: 1000),
        rest: const Duration(seconds: 3),
        builder: (beat, _) => CustomPaint(
          size: Size.infinite,
          painter: _TrendPainter(widget, _draw, beat),
        ),
      ),
    ),
  );
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.look, this.draw, this.beat)
    : super(repaint: Listenable.merge([draw, beat]));

  final TrendChart look;
  final Animation<double> draw, beat;

  @override
  void paint(Canvas canvas, Size size) {
    final values = look.values;
    if (values.isEmpty) return;
    // Returns can make a day negative.
    final low = math.min(0, values.reduce(math.min)).toDouble();
    final high = math.max(0, values.reduce(math.max)).toDouble();
    const edge = 8.0;
    final room = Rect.fromLTRB(
      edge,
      edge,
      size.width - edge,
      size.height - edge,
    );
    double y(num v) => high == low
        ? room.bottom
        : room.bottom - (v - low) / (high - low) * room.height;

    if (look.shape == TrendShape.bars) {
      _bars(canvas, room, y);
    } else {
      _line(canvas, room, y);
    }
  }

  void _bars(Canvas canvas, Rect room, double Function(num) y) {
    final values = look.values;
    final step = room.width / values.length;
    final width = math.min(step * 0.62, 14.0);
    for (var i = 0; i < values.length; i++) {
      final t = Curves.easeOutCubic.transform(
        ((draw.value * 1.6) - 0.6 * i / values.length).clamp(0.0, 1.0),
      );
      final x = room.right - step * (i + 0.5);
      final zero = y(0), top = y(values[i]);
      var bar = Rect.fromLTRB(
        x - width / 2,
        math.min(zero, zero + (top - zero) * t),
        x + width / 2,
        math.max(zero, zero + (top - zero) * t),
      );
      // A day of nothing is still a day.
      if (bar.height < 2) bar = Rect.fromLTWH(bar.left, zero - 2, width, 2);
      final last = i == values.length - 1;
      final alpha = last
          ? 0.85 + 0.15 * math.sin(beat.value * 2 * math.pi)
          : 0.45;
      canvas.drawRRect(
        RRect.fromRectAndRadius(bar, Radius.circular(math.min(4, width / 2))),
        Paint()..color = look.color.withValues(alpha: alpha),
      );
    }
  }

  void _line(Canvas canvas, Rect room, double Function(num) y) {
    final values = look.values;
    final step = values.length < 2 ? 0.0 : room.width / (values.length - 1);
    final points = [
      for (var i = 0; i < values.length; i++)
        Offset(room.right - step * i, y(values[i])),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i], middle = (a.dx + b.dx) / 2;
      // Flat at each day, so the curve never goes beyond the numbers.
      path.cubicTo(middle, a.dy, middle, b.dy, b.dx, b.dy);
    }
    final t = Curves.easeInOutCubic.transform(draw.value);
    final fill = Path.from(path)
      ..lineTo(points.last.dx, room.bottom + 6)
      ..lineTo(points.first.dx, room.bottom + 6)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            look.color.withValues(alpha: 0.26 * t),
            look.color.withValues(alpha: 0),
          ],
        ).createShader(room),
    );

    var end = points.first;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..color = look.color;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * t), stroke);
      end = metric.getTangentForOffset(metric.length * t)?.position ?? end;
    }
    canvas
      ..drawCircle(
        end,
        5 + 5 * beat.value,
        Paint()..color = look.color.withValues(alpha: 0.35 * (1 - beat.value)),
      )
      ..drawCircle(end, 5, Paint()..color = look.color)
      ..drawCircle(end, 2.4, Paint()..color = look.mark);
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.look != look;
}

/// Lets the user set the line as they like. Each choice shows at once.
Future<void> showTrendOptions(
  BuildContext context, {
  required HomeLook look,
  required ValueChanged<HomeLook> onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.white,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) {
    var now = look;
    return StatefulBuilder(
      builder: (context, setSheet) {
        void pick(HomeLook next) {
          setSheet(() => now = next);
          onChanged(next);
        }

        Widget choice<T>(
          String title,
          List<T> all,
          T chosen,
          String Function(T) label,
          ValueChanged<T> onPick,
        ) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.midGray,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final value in all)
                    ChoiceChip(
                      label: Text(label(value)),
                      selected: value == chosen,
                      onSelected: (_) => onPick(value),
                      showCheckmark: false,
                      backgroundColor: AppColors.lightGray,
                      selectedColor: AppColors.accent,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: value == chosen
                            ? AppColors.on(AppColors.accent)
                            : AppColors.black,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'المؤشر في الشاشة الرئيسية',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 18),
                choice(
                  'ما يعرضه',
                  TrendMetric.values,
                  now.metric,
                  (m) => m.label,
                  (m) => pick(now.copyWith(metric: m)),
                ),
                choice(
                  'الفترة',
                  TrendPeriod.values,
                  now.period,
                  (p) => p.label,
                  (p) => pick(now.copyWith(period: p)),
                ),
                choice(
                  'الشكل',
                  TrendShape.values,
                  now.shape,
                  (s) => s.label,
                  (s) => pick(now.copyWith(shape: s)),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);
