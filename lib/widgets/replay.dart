import 'dart:async';

import 'package:flutter/material.dart';

/// Plays something short, rests, and plays it again, for as long as it is on
/// the screen. Nothing is drawn while it rests, so it costs the battery little.
/// Whoever turned animations off on the phone sees it finished and still.
class Replay extends StatefulWidget {
  const Replay({
    super.key,
    required this.builder,
    this.play = const Duration(milliseconds: 1600),
    this.rest = const Duration(seconds: 5),
    this.delay = Duration.zero,
    this.enterAt = 0,
  });

  /// [first] while it has not yet played to the end once.
  final Widget Function(Animation<double> play, bool first) builder;
  final Duration play, rest, delay;

  /// Where the first time starts from.
  final double enterAt;

  @override
  State<Replay> createState() => _ReplayState();
}

class _ReplayState extends State<Replay> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: widget.play,
    value: widget.enterAt,
  )..addStatusListener(_onStatus);
  Timer? _next;
  bool _first = true, _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _next?.cancel();
      _next = null;
      _first = false;
      _clock.value = 1;
    } else if (_next == null && !_clock.isAnimating) {
      _next = Timer(widget.delay, () => _clock.forward());
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _still) return;
    if (_first) setState(() => _first = false);
    _next = Timer(widget.rest, () => _clock.forward(from: 0));
  }

  @override
  void dispose() {
    _next?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_clock, _first);
}
