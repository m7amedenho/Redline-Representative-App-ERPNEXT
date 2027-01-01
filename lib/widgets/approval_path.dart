import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum StepKind { done, current, waiting, refused, edit, approved }

/// The way of a document through its approval, as it went and as it will go:
/// (state, where it stands). A refusal or a request for changes appears where
/// it happened; otherwise neither is part of the way.
List<(String, StepKind)> approvalPath(
  List<String> states,
  String? current,
  String? origin,
) {
  const refused = 'مرفوض', edit = 'مطلوب تعديل';
  bool approved(String state) => state.startsWith('معتمد');
  final side = current == refused || current == edit;
  // More than one way to end: the one taken, else the first.
  final end = current != null && approved(current)
      ? current
      : states.where(approved).firstOrNull;
  final way = [
    for (final s in states)
      if (s != refused && s != edit && (!approved(s) || s == end)) s,
  ];
  if (side) {
    // Not known where it came from: only that it was sent.
    final from = math.max(0, origin == null ? 0 : way.indexOf(origin));
    return [
      for (final (i, s) in way.indexed) ...[
        if (i <= from)
          (s, StepKind.done)
        else if (current == edit)
          (s, StepKind.waiting),
        if (i == from)
          (current!, current == edit ? StepKind.edit : StepKind.refused),
      ],
    ];
  }
  final at = current == null ? -1 : way.indexOf(current);
  return [
    for (final (i, s) in way.indexed)
      (
        s,
        i < at
            ? StepKind.done
            : i > at
            ? StepKind.waiting
            : approved(s)
            ? StepKind.approved
            : StepKind.current,
      ),
  ];
}

/// [approvalPath] drawn: the steps taken come one after the other, the line
/// running between them, and where the document is now keeps breathing.
class ApprovalPath extends StatefulWidget {
  const ApprovalPath({
    super.key,
    required this.states,
    required this.current,
    this.origin,
  });

  final List<String> states;
  final String? current;

  /// The state just before [current], when the server knows it.
  final String? origin;

  @override
  State<ApprovalPath> createState() => _ApprovalPathState();
}

class _ApprovalPathState extends State<ApprovalPath>
    with TickerProviderStateMixin {
  late final _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _enter.value = 1;
      _beat.stop();
    } else {
      if (!_enter.isCompleted) _enter.forward();
      if (!_beat.isAnimating) _beat.repeat();
    }
  }

  @override
  void didUpdateWidget(ApprovalPath old) {
    super.didUpdateWidget(old);
    if (!_still &&
        (old.current != widget.current || old.origin != widget.origin)) {
      _enter.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    _beat.dispose();
    super.dispose();
  }

  static Color _color(StepKind kind) => switch (kind) {
    StepKind.done || StepKind.approved => AppColors.success,
    StepKind.current => AppColors.accentInk,
    StepKind.refused => AppColors.danger,
    StepKind.edit => AppColors.warning,
    StepKind.waiting => AppColors.midGray,
  };

  static String _said(StepKind kind) => switch (kind) {
    StepKind.done => 'تمت',
    StepKind.approved => 'معتمد',
    StepKind.current => 'المرحلة الحالية',
    StepKind.refused => 'مرفوض',
    StepKind.edit => 'بانتظار التعديل',
    StepKind.waiting => 'لم تبدأ بعد',
  };

  /// How far the part [from]..[to] of the entrance has come.
  double _part(double from, double to, Curve curve) => curve.transform(
    ((_enter.value - from) / (to - from)).clamp(0.0, 1.0).toDouble(),
  );

  @override
  Widget build(BuildContext context) {
    final steps = approvalPath(widget.states, widget.current, widget.origin);
    if (steps.isEmpty) return const SizedBox.shrink();
    final each = 1 / steps.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_enter, _beat]),
          builder: (context, _) => Column(
            children: [
              for (final (i, (state, kind)) in steps.indexed)
                _step(
                  i,
                  state,
                  kind,
                  next: i + 1 < steps.length ? steps[i + 1].$2 : null,
                  seen: _part(
                    i * each * 0.8,
                    i * each * 0.8 + 0.2,
                    Curves.easeOutBack,
                  ),
                  line: _part(
                    i * each * 0.8 + 0.12,
                    i * each * 0.8 + 0.12 + each * 0.8,
                    Curves.easeInOut,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _step(
    int index,
    String state,
    StepKind kind, {
    required StepKind? next,
    required double seen,
    required double line,
  }) {
    final color = _color(kind);
    final waiting = kind == StepKind.waiting;
    final here = kind != StepKind.done && !waiting;
    // The line already walked; the one ahead of the current step is grey.
    final walked = kind == StepKind.done && next != null;
    return Semantics(
      container: true,
      label: '$state، ${_said(kind)}',
      excludeSemantics: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 44,
              child: CustomPaint(
                painter: _RailPainter(
                  color: color,
                  nextColor: next == null ? null : _color(next),
                  walked: walked ? line : 0,
                  // A dot runs ahead from the current step to the next one.
                  running: kind == StepKind.current && next != null && !_still
                      ? _beat.value
                      : null,
                  halo: here && !_still && kind != StepKind.approved
                      ? _beat.value
                      : null,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Transform.scale(
                    scale: seen,
                    child: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: waiting ? AppColors.white : color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: waiting ? AppColors.line : color,
                          width: 2,
                        ),
                      ),
                      child: switch (kind) {
                        StepKind.done || StepKind.approved => CustomPaint(
                          size: const Size(16, 16),
                          painter: _CheckPainter(line),
                        ),
                        StepKind.refused => const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: AppColors.white,
                        ),
                        StepKind.edit => const Icon(
                          Icons.edit_rounded,
                          size: 16,
                          color: AppColors.white,
                        ),
                        StepKind.current || StepKind.waiting => Text(
                          '${index + 1}',
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: waiting
                                ? AppColors.midGray
                                : AppColors.on(color),
                          ),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Opacity(
                opacity: seen.clamp(0.0, 1.0).toDouble(),
                child: Transform.translate(
                  offset: Offset(
                    (Directionality.of(context) == TextDirection.rtl
                            ? -12
                            : 12) *
                        (1 - seen.clamp(0.0, 1.0)),
                    0,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1, bottom: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: here
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: waiting
                                ? AppColors.midGray
                                : AppColors.black,
                          ),
                        ),
                        Text(
                          _said(kind),
                          style: TextStyle(
                            fontSize: 12,
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line down to the next step, and the ring around the current one.
class _RailPainter extends CustomPainter {
  const _RailPainter({
    required this.color,
    required this.nextColor,
    required this.walked,
    required this.running,
    required this.halo,
  });

  final Color color;
  final Color? nextColor;
  final double walked;
  final double? running;
  final double? halo;

  static const _radius = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    if (nextColor != null) {
      const top = _radius * 2 + 3;
      final bottom = size.height - 3;
      final line = Paint()
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = AppColors.line;
      canvas.drawLine(Offset(x, top), Offset(x, bottom), line);
      if (walked > 0) {
        final end = top + (bottom - top) * walked;
        canvas.drawLine(
          Offset(x, top),
          Offset(x, end),
          line
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color, nextColor!],
            ).createShader(Rect.fromLTRB(x - 2, top, x + 2, bottom)),
        );
      }
      if (running case final at?) {
        final t = Curves.easeInOut.transform(at);
        canvas.drawCircle(
          Offset(x, top + (bottom - top) * t),
          3.5,
          Paint()
            ..color = color.withValues(alpha: math.sin(at * math.pi) * 0.9),
        );
      }
    }
    if (halo case final at?) {
      canvas.drawCircle(
        Offset(x, _radius),
        _radius + 6 * Curves.easeOut.transform(at),
        Paint()..color = color.withValues(alpha: 0.28 * (1 - at)),
      );
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.walked != walked ||
      old.running != running ||
      old.halo != halo ||
      old.color != color ||
      old.nextColor != nextColor;
}

/// A tick that writes itself.
class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final tick = Path()
      ..moveTo(size.width * 0.12, size.height * 0.55)
      ..lineTo(size.width * 0.4, size.height * 0.82)
      ..lineTo(size.width * 0.9, size.height * 0.22);
    final whole = tick.computeMetrics().first;
    canvas.drawPath(
      whole.extractPath(0, whole.length * t),
      Paint()
        ..color = AppColors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t;
}
