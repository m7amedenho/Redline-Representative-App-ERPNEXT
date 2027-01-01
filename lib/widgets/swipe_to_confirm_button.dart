import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Full-width "slide to confirm" control for sensitive/final actions
/// (sending an invoice, submitting an order, confirming a collection).
///
/// The app is RTL, so the handle starts on the right edge and the user
/// drags it to the left to confirm — matching natural RTL reading/swipe
/// direction rather than mirroring an LTR pattern.
///
/// [onConfirmed] resolves to the REAL outcome (`true`/`false`) of whatever
/// network call it triggers — the button used to flip to its green
/// "confirmed" state the instant the swipe gesture completed, regardless
/// of whether the actual submission succeeded, which meant a real server
/// error could show as "تم التحصيل"/"تم الحفظ" with a green checkmark.
/// Confirmed live: a real "خطأ غير متوقع" during a payment collection
/// still rendered the button as fully succeeded. Now the button waits for
/// the real result and shows a red failure state (auto-resetting so the
/// rep can retry) when it comes back false/throws.
class SwipeToConfirmButton extends StatefulWidget {
  const SwipeToConfirmButton({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.confirmedLabel = 'تم التأكيد',
    this.failedLabel = 'لم تكتمل العملية، يُرجى المحاولة مرة أخرى',
    this.queuedLabel = 'محفوظ محليًا - سيُرسل عند توفر الاتصال',
    this.wasQueued,
    this.height = 64,
    this.autoResetAfter,
  });

  /// Text shown behind the handle before confirmation.
  final String label;

  /// Text shown once the swipe completes AND the operation actually
  /// succeeded (sent to and confirmed by the server).
  final String confirmedLabel;

  /// Text shown briefly (red) when the operation fails.
  final String failedLabel;

  /// Text shown (gray, not green) when [onConfirmed] succeeded but
  /// [wasQueued] says it was only saved to the offline queue, not actually
  /// sent — see that callback's doc comment.
  final String queuedLabel;

  /// Called once, immediately after [onConfirmed] resolves to `true` —
  /// return `true` if that success was really "saved to the local queue
  /// offline" rather than "confirmed by the server". Distinguishes the two
  /// so a rep never mistakes a queued save for one the server has actually
  /// seen: gray+[queuedLabel] instead of green+[confirmedLabel]. The real
  /// green confirmation for a queued item happens later, on the sync queue
  /// screen, once it actually uploads — this button's own state doesn't
  /// live-track that (the form is usually already reset/reused by then).
  /// Leave null for actions that are never queued (edits, comments,
  /// workflow actions, or anything genuinely online-only).
  final bool Function()? wasQueued;

  /// Called once the handle reaches the end of the track — must resolve to
  /// `true` on real success, `false` on failure. A thrown exception is
  /// treated the same as `false`.
  final Future<bool> Function() onConfirmed;

  final double height;

  /// If set, the button returns to its idle state after this long once
  /// confirmed — useful for demo/testing. Leave null for one-shot actions
  /// that navigate away on confirm (invoices, orders, etc).
  final Duration? autoResetAfter;

  /// Whether one of them is saving, or showing that it has saved.
  static final running = ValueNotifier(false);

  static _SwipeToConfirmButtonState? _active;

  /// Shows on the button being used that the work is saved, and waits for it
  /// to be seen: called before leaving the page. Nothing when none is in use.
  static Future<void> celebrate({bool? queued}) async =>
      _active?._celebrate(queued);

  @override
  State<SwipeToConfirmButton> createState() => _SwipeToConfirmButtonState();
}

class _SwipeToConfirmButtonState extends State<SwipeToConfirmButton>
    with TickerProviderStateMixin {
  static const double _handleSize = 52;
  static const double _trackPadding = 6;
  static const double _completeThreshold = 0.82;

  late final _snapController = AnimationController(vsync: this);
  late final _shimmerController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  /// The tick that answers a save, or the shake of a failure.
  late final _answer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Animation<double>? _snapAnimation;
  Timer? _reset;

  double _progress = 0; // 0 = handle at start (right), 1 = reached end (left)
  bool _confirmed = false;
  bool _confirmedWasQueued = false;
  bool _confirming = false;
  bool _failed = false;

  bool get _locked => _confirmed || _confirming || _failed;
  bool get _far => _progress >= _completeThreshold;

  @override
  void dispose() {
    if (SwipeToConfirmButton._active == this) {
      SwipeToConfirmButton._active = null;
    }
    _reset?.cancel();
    _snapController.dispose();
    _shimmerController.dispose();
    _answer.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    if (_locked) return;
    _snapController.stop();
    HapticFeedback.selectionClick();
  }

  void _onDragUpdate(DragUpdateDetails details, double maxTravel) {
    if (_locked || maxTravel <= 0) return;
    final far = _far;
    setState(() {
      _progress = (_progress - details.delta.dx / maxTravel).clamp(0.0, 1.0);
    });
    // Felt in the hand: letting go now saves.
    if (_far != far) HapticFeedback.selectionClick();
  }

  void _onDragEnd(DragEndDetails details) {
    if (_locked) return;

    if (_progress >= _completeThreshold) {
      _runConfirm();
    } else {
      _springBackToStart();
    }
  }

  /// A tap does not save: it asks, for whoever does not know the swipe.
  Future<void> _onTap() async {
    if (_locked) return;
    final label = widget.label.replaceFirst(RegExp('^اسحب ل'), '');
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: const Text('يُرجى التأكد من صحة البيانات قبل المتابعة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('مراجعة البيانات'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted || _locked) return;
    await _runConfirm();
  }

  Future<void> _runConfirm() async {
    HapticFeedback.mediumImpact();
    setState(() => _confirming = true);
    _moveTo(1, const Duration(milliseconds: 260), Curves.easeOutCubic);
    SwipeToConfirmButton._active = this;
    SwipeToConfirmButton.running.value = true;
    bool success;
    try {
      success = await widget.onConfirmed();
      if (success) await _celebrate();
    } catch (_) {
      success = false;
    } finally {
      if (SwipeToConfirmButton._active == this) {
        SwipeToConfirmButton._active = null;
      }
      SwipeToConfirmButton.running.value = SwipeToConfirmButton._active != null;
    }
    if (!mounted) return;

    if (success) {
      final resetAfter = widget.autoResetAfter;
      if (resetAfter != null) {
        _reset = Timer(resetAfter, () {
          _answer.value = 0;
          setState(() => _confirmed = _confirmedWasQueued = false);
          _springBackToStart();
        });
      }
      return;
    }

    HapticFeedback.heavyImpact();
    setState(() {
      _confirming = _confirmed = false;
      _failed = true;
    });
    unawaited(_answer.forward(from: 0));
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    _answer.value = 0;
    setState(() => _failed = false);
    _springBackToStart();
  }

  Future<void> _celebrate([bool? queued]) async {
    if (!mounted || _confirmed) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _confirming = false;
      _confirmed = true;
      _confirmedWasQueued = queued ?? widget.wasQueued?.call() ?? false;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _answer.value = 1;
      return;
    }
    unawaited(_answer.forward(from: 0));
    // By the clock, so that a page no longer on screen is not waited for.
    await Future<void>.delayed(const Duration(milliseconds: 1000));
  }

  void _springBackToStart() =>
      _moveTo(0, const Duration(milliseconds: 500), Curves.elasticOut);

  void _moveTo(double end, Duration duration, Curve curve) {
    _snapAnimation?.removeListener(_follow);
    _snapController
      ..stop()
      ..duration = duration;
    _snapAnimation = Tween<double>(begin: _progress, end: end).animate(
      CurvedAnimation(parent: _snapController, curve: curve),
    )..addListener(_follow);
    _snapController.forward(from: 0);
  }

  void _follow() => setState(() => _progress = _snapAnimation!.value);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = constraints.maxWidth;
        final maxTravel = trackWidth - _handleSize - _trackPadding * 2;
        final handleOffset = _trackPadding + _progress * maxTravel;
        final textOpacity = (1 - _progress * 1.6).clamp(0.0, 1.0);

        final semanticsLabel = _failed
            ? widget.failedLabel
            : (_confirmed
                  ? (_confirmedWasQueued
                        ? widget.queuedLabel
                        : widget.confirmedLabel)
                  : widget.label);

        return Semantics(
          label: semanticsLabel,
          hint: 'اسحب من اليمين إلى اليسار أو اضغط للتأكيد',
          button: true,
          enabled: !_locked,
          onTap: _locked ? null : _onTap,
          child: GestureDetector(
            onTap: _onTap,
            child: _buildTrack(handleOffset, textOpacity, maxTravel),
          ),
        );
      },
    );
  }

  Color get _trackColor {
    if (_failed) return AppColors.danger;
    if (_confirmed) {
      return _confirmedWasQueued ? AppColors.midGray : AppColors.success;
    }
    return AppColors.deep;
  }

  /// Written in the middle of the button: the handle is on one side, and as
  /// much is kept free on both.
  Widget _text(String text, {required double opacity}) => AnimatedOpacity(
    duration: const Duration(milliseconds: 180),
    opacity: opacity,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 72),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          style: const TextStyle(
            color: AppColors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  Widget _buildTrack(
    double handleOffset,
    double textOpacity,
    double maxTravel,
  ) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: _trackColor,
        borderRadius: BorderRadius.circular(widget.height / 2),
      ),
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          // What is already drawn past fills up behind the handle.
          if (!_confirmed && !_failed)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: handleOffset + _handleSize + _trackPadding,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.white.withValues(
                    alpha: 0.16 * _progress.clamp(0.0, 1.0),
                  ),
                  borderRadius: BorderRadius.circular(widget.height / 2),
                ),
              ),
            ),
          _text(widget.label, opacity: _locked ? 0 : textOpacity),
          if (_confirming) _text('يُرجى الانتظار', opacity: 1),
          if (_confirmed)
            _text(
              _confirmedWasQueued ? widget.queuedLabel : widget.confirmedLabel,
              opacity: 1,
            ),
          if (_failed) _text(widget.failedLabel, opacity: 1),
          if (!_locked)
            Positioned(
              left: 14,
              child: IgnorePointer(
                child: Opacity(
                  opacity: (1 - _progress * 2.5).clamp(0.0, 1.0),
                  child: _ShimmerChevrons(controller: _shimmerController),
                ),
              ),
            ),
          Positioned(
            right: handleOffset,
            child: GestureDetector(
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: (d) => _onDragUpdate(d, maxTravel),
              onHorizontalDragEnd: _onDragEnd,
              child: _handle(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _handle() {
    final answered = _confirmed || _failed;
    final color = answered ? AppColors.white : AppColors.accent;
    final ink = answered ? _trackColor : AppColors.on(AppColors.accent);
    final icon = _failed
        ? Icons.close_rounded
        : _confirmed
        ? (_confirmedWasQueued
              ? Icons.cloud_upload_rounded
              : Icons.check_rounded)
        : _far
        ? Icons.check_rounded
        : Icons.chevron_right_rounded;
    return AnimatedBuilder(
      animation: _answer,
      builder: (context, child) {
        final t = _answer.value;
        // Winds up, springs over its size and settles.
        final pop = _confirmed
            ? 1 + 0.3 * math.sin(t * math.pi * 3) * (1 - t)
            : 1.0;
        final shake = _failed ? math.sin(t * math.pi * 8) * 6 * (1 - t) : 0.0;
        return Transform.translate(
          offset: Offset(shake, 0),
          child: CustomPaint(
            painter: _confirmed && t < 1 ? _BurstPainter(t) : null,
            child: Transform.scale(scale: pop, child: child),
          ),
        );
      },
      child: Container(
        width: _handleSize,
        height: _handleSize,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: _confirming
            ? Padding(
                padding: const EdgeInsets.all(14),
                child: CircularProgressIndicator(strokeWidth: 2.4, color: ink),
              )
            : _confirmed && !_confirmedWasQueued
            ? AnimatedBuilder(
                animation: _answer,
                builder: (_, _) => CustomPaint(
                  painter: _TickPainter(
                    Curves.easeOutCubic.transform(
                      (_answer.value / 0.55).clamp(0.0, 1.0),
                    ),
                    ink,
                  ),
                ),
              )
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: Icon(icon, key: ValueKey(icon), color: ink, size: 27),
              ),
      ),
    );
  }
}

/// A tick that writes itself.
class _TickPainter extends CustomPainter {
  const _TickPainter(this.t, this.color);

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    final way = Path()
      ..moveTo(size.width * 0.29, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.67)
      ..lineTo(size.width * 0.72, size.height * 0.36);
    final whole = way.computeMetrics().first;
    canvas.drawPath(
      whole.extractPath(0, whole.length * t),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) => old.t != t || old.color != color;
}

/// A ring and sparks that leave the handle as the tick is written.
class _BurstPainter extends CustomPainter {
  const _BurstPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final far = Curves.easeOutCubic.transform(t), fade = 1 - t;
    final center = size.center(Offset.zero), radius = size.width / 2;
    canvas.drawCircle(
      center,
      radius + 22 * far,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4 * fade
        ..color = AppColors.white.withValues(alpha: 0.6 * fade),
    );
    const colors = [AppColors.white, Color(0xFFFFD54F), Color(0xFFA5D6A7)];
    for (var i = 0; i < 10; i++) {
      final angle = i * math.pi / 5 + 0.3;
      final away = radius + (i.isEven ? 34 : 22) * far;
      canvas.drawCircle(
        center + Offset(math.cos(angle), math.sin(angle)) * away,
        (i.isEven ? 3.6 : 2.6) * fade + 0.4,
        Paint()..color = colors[i % 3].withValues(alpha: math.min(1, fade * 2)),
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t;
}

/// Keeps a [SwipeToConfirmButton] out of reach, and dim, while it cannot be
/// used; one that is at work stays bright.
class SwipeGate extends StatelessWidget {
  const SwipeGate({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !enabled,
    child: ValueListenableBuilder(
      valueListenable: SwipeToConfirmButton.running,
      builder: (_, running, child) => AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: enabled || running ? 1 : 0.4,
        child: child,
      ),
      child: child,
    ),
  );
}

/// Three small chevrons that light up in sequence, hinting the drag
/// direction with a continuous shimmer instead of a single static arrow.
class _ShimmerChevrons extends StatelessWidget {
  const _ShimmerChevrons({required this.controller});

  final Animation<double> controller;

  static const _chevronCount = 3;
  static const _staggerStep = 0.18;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(_chevronCount, (i) {
            // Each chevron's own pulse cycle is offset from the next so the
            // light appears to travel across all three, looping forever.
            final phase = (controller.value - i * _staggerStep) % 1.0;
            final opacity = (1 - (phase * 2 - 1).abs()).clamp(0.15, 1.0);
            return Opacity(
              opacity: opacity,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 1),
                child: Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.white,
                  size: 16,
                ),
              ),
            );
          }),
        );
      },
    );
  }
}
