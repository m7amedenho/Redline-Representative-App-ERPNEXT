import 'package:flutter/material.dart';

/// How everything that folds opens and closes, [ExpansionTile]s too.
const foldStyle = AnimationStyle(
  duration: Duration(milliseconds: 320),
  reverseDuration: Duration(milliseconds: 260),
  curve: Curves.easeInOutCubic,
  reverseCurve: Curves.easeInOutCubic,
);

/// Slides [child] open under what was tapped, and back. Closed, it is not
/// there at all.
class Fold extends StatefulWidget {
  const Fold({required this.open, required this.child, super.key});

  final bool open;
  final Widget child;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> with SingleTickerProviderStateMixin {
  late final _at = AnimationController(
    vsync: this,
    duration: foldStyle.duration,
    reverseDuration: foldStyle.reverseDuration,
    value: widget.open ? 1 : 0,
  )..addStatusListener((_) => setState(() {}));
  late final _height = CurvedAnimation(parent: _at, curve: foldStyle.curve!);
  late final _shade = CurvedAnimation(
    parent: _at,
    curve: const Interval(0.25, 1, curve: Curves.easeOut),
  );

  @override
  void didUpdateWidget(Fold old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _at.value = widget.open ? 1 : 0;
    } else if (widget.open) {
      _at.forward();
    } else {
      _at.reverse();
    }
  }

  @override
  void dispose() {
    _height.dispose();
    _shade.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !widget.open && _at.isDismissed
      ? const SizedBox.shrink()
      : SizeTransition(
          sizeFactor: _height,
          alignment: Alignment.topCenter,
          child: FadeTransition(
            opacity: _shade,
            child: SizedBox(width: double.infinity, child: widget.child),
          ),
        );
}

/// The arrow beside a title that folds: it turns over as it opens.
class FoldArrow extends StatelessWidget {
  const FoldArrow({required this.open, required this.color, super.key});

  final bool open;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? 0.5 : 0,
    duration: foldStyle.duration!,
    curve: foldStyle.curve!,
    child: Icon(Icons.expand_more_rounded, color: color),
  );
}
