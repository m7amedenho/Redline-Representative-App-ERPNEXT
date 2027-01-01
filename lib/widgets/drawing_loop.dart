import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Keeps a drawing alive for as long as it is on the screen: it draws itself,
/// moves for a while, goes back to nothing, and starts again. Whoever turned
/// animations off on the phone sees it finished and still.
class DrawingLoop extends StatefulWidget {
  const DrawingLoop({super.key, required this.height, required this.painter});

  final double height;

  /// t: how much is drawn, 0 to 1. beat: 0 to 1 over the whole round, for what
  /// keeps moving.
  final CustomPainter Function(double t, double beat) painter;

  static const round = Duration(milliseconds: 5000);
  static const _drawn = 0.3, _erased = 0.88;

  /// How much is drawn at [beat].
  static double drawnAt(double beat) => beat < _drawn
      ? Curves.easeInOutCubic.transform(beat / _drawn)
      : beat < _erased
      ? 1
      : 1 - Curves.easeIn.transform((beat - _erased) / (1 - _erased));

  @override
  State<DrawingLoop> createState() => _DrawingLoopState();
}

class _DrawingLoopState extends State<DrawingLoop>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: DrawingLoop.round,
  );
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: AnimatedBuilder(
          animation: _clock,
          builder: (_, _) {
            if (_still) return CustomPaint(painter: widget.painter(1, 0));
            final beat = _clock.value;
            // A whole number of swings, so a round ends where it began.
            final swing = math.sin(beat * 4 * math.pi);
            return Transform.translate(
              offset: Offset(0, -3 * swing),
              child: Transform.rotate(
                angle: 0.018 * math.sin(beat * 2 * math.pi),
                child: CustomPaint(
                  painter: widget.painter(DrawingLoop.drawnAt(beat), beat),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// The size of a mark that beats at [beat], around 1.
double pulse(double beat) => 1 + 0.1 * math.sin(beat * 10 * math.pi);
