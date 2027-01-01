import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'fold.dart';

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

/// One move of a document: who took it from a state to the next, and when.
typedef PathMove = ({String from, String to, String by, DateTime? at});

/// «يومين»: a number of days as it is said.
String daysText(int days) => _count(days, 'يوم', 'يومين', 'أيام', 'يومًا');

String _count(int n, String one, String two, String few, String many) =>
    switch (n) {
      1 => one,
      2 => two,
      <= 10 => '$n $few',
      _ => '$n $many',
    };

/// «منذ 3 ساعات», by the day after the first one.
String sinceText(DateTime at, DateTime now) {
  final gone = now.difference(at);
  if (gone.inMinutes < 1) return 'الآن';
  if (gone.inHours < 1) {
    return 'منذ ${_count(gone.inMinutes, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة')}';
  }
  if (gone.inHours < 24) {
    return 'منذ ${_count(gone.inHours, 'ساعة', 'ساعتين', 'ساعات', 'ساعة')}';
  }
  return 'منذ ${daysText(gone.inDays)}';
}

/// «30/12، 9:05 ص»
String momentText(DateTime at) {
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final minute = '${at.minute}'.padLeft(2, '0');
  return '${at.day}/${at.month}، $hour:$minute ${at.hour < 12 ? 'ص' : 'م'}';
}

/// One person, or one step nobody is known for yet.
typedef _Row = ({
  List<String> people,
  String title,
  String note,
  StepKind kind,
  bool here,
});

/// Everybody a document went through and what each did with it, whoever has it
/// now, then whoever it goes to next.
class ApprovalPath extends StatefulWidget {
  const ApprovalPath({
    super.key,
    required this.states,
    required this.current,
    this.origin,
    this.decidedBy,
    this.holders = const [],
    this.moves = const [],
    this.ahead = const {},
    this.pictures = const {},
    this.now,
  });

  final List<String> states;
  final String? current;

  /// The state just before [current], when the server knows it.
  final String? origin;

  /// Who made the last move: refused it, asked for a change or approved it.
  final String? decidedBy;

  /// Who has to act on it now.
  final List<String> holders;

  /// Everything done to it so far, oldest first; empty when not known.
  final List<PathMove> moves;

  /// Who will have to act at each state still to come.
  final Map<String, List<String>> ahead;

  /// The pictures of those who have one, by name.
  final Map<String, Uint8List> pictures;

  /// Instead of the clock, in tests.
  final DateTime? now;

  @override
  State<ApprovalPath> createState() => _ApprovalPathState();
}

class _ApprovalPathState extends State<ApprovalPath>
    with SingleTickerProviderStateMixin {
  static const _draft = 'مسودة', _edit = 'مطلوب تعديل', _refused = 'مرفوض';

  /// How much of a long history is shown at once.
  static const _recent = 3;

  late final _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );

  bool _still = false, _all = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _run();
  }

  @override
  void didUpdateWidget(ApprovalPath old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _all = false;
    _run();
  }

  /// Nothing moves once it has ended.
  void _run() {
    if (_still || _ended) {
      _beat.stop();
    } else if (!_beat.isAnimating) {
      _beat.repeat();
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  bool get _approved => widget.current?.startsWith('معتمد') ?? false;
  bool get _ended => _approved || widget.current == _refused;

  static Color _color(StepKind kind) => switch (kind) {
    StepKind.done || StepKind.approved => AppColors.success,
    StepKind.current => AppColors.accentInk,
    StepKind.refused => AppColors.danger,
    StepKind.edit => AppColors.warning,
    StepKind.waiting => AppColors.midGray,
  };

  /// Whose turn a state is: «في انتظار الحسابات» is «الحسابات».
  static String _role(String state) {
    if (state == _draft || state == _edit) return 'صاحب المستند';
    if (state.startsWith('معتمد')) return 'الاعتماد النهائي';
    return state.replaceFirst('في انتظار ', '');
  }

  static (String, StepKind) _did(PathMove move) {
    if (move.to == _refused) return ('رفض المستند', StepKind.refused);
    if (move.to == _edit) return ('طلب تعديل المستند', StepKind.edit);
    if (move.to.startsWith('معتمد')) {
      return ('اعتمد المستند نهائيًا', StepKind.approved);
    }
    return switch (move.from) {
      _draft => ('أرسل المستند', StepKind.done),
      _edit => ('أعاد الإرسال بعد التعديل', StepKind.done),
      _ => ('وافق على المستند', StepKind.done),
    };
  }

  /// The moves told, when they do lead to where the document is.
  List<PathMove> get _told =>
      widget.moves.lastOrNull?.to == widget.current ? widget.moves : const [];

  List<_Row> _past(List<(String, StepKind)> steps) {
    final told = _told;
    if (told.isNotEmpty) {
      return [
        for (final (i, move) in told.indexed)
          () {
            final (did, kind) = _did(move);
            return (
              people: [move.by],
              title: move.by,
              note: [
                did,
                if (move.at case final at?) momentText(at),
              ].join(' · '),
              kind: kind,
              here: _ended && i == told.length - 1,
            );
          }(),
      ];
    }
    // Only the steps are known, and perhaps who made the last of them.
    final by = widget.decidedBy;
    return [
      for (final (state, kind) in steps)
        if (kind != StepKind.waiting && kind != StepKind.current)
          (
            people: kind == StepKind.done || by == null ? const [] : [by],
            title: kind == StepKind.done ? _role(state) : by ?? state,
            note: switch (kind) {
              StepKind.refused => 'رفض المستند',
              StepKind.edit => 'طلب تعديل المستند',
              StepKind.approved => 'اعتمد المستند نهائيًا',
              _ => 'تمت',
            },
            kind: kind,
            here: _ended && kind != StepKind.done,
          ),
    ];
  }

  List<_Row> _rest(List<(String, StepKind)> steps) {
    if (_ended) return const [];
    final current = widget.current;
    final at = _told.lastOrNull?.at;
    final since = at == null
        ? null
        : sinceText(at, widget.now ?? DateTime.now());
    var next = true;
    return [
      if (current != null)
        (
          people: widget.holders,
          title: widget.holders.isEmpty
              ? _role(current)
              : widget.holders.join(' أو '),
          note: [
            switch (current) {
              _draft => 'لم يُرسل المستند بعد',
              _edit => 'بانتظار تعديل المستند',
              _ => 'بانتظار الموافقة',
            },
            if (current != _draft) ?since,
          ].join(' '),
          kind: current == _edit ? StepKind.edit : StepKind.current,
          here: true,
        ),
      for (final state in _coming(steps))
        // Where nobody has to act, it does not stop.
        if (widget.ahead[state]?.isNotEmpty ?? true)
          () {
            final people = widget.ahead[state] ?? const <String>[];
            final first = next;
            next = false;
            return (
              people: people,
              title: people.isEmpty ? _role(state) : people.join(' أو '),
              note: [
                if (people.isNotEmpty) _role(state),
                first ? 'الخطوة التالية' : 'بعد ذلك',
              ].join(' · '),
              kind: StepKind.waiting,
              here: false,
            );
          }(),
    ];
  }

  /// The states still to come. One sent back to be changed starts again from
  /// where it was first sent, whoever asked for the change.
  Iterable<String> _coming(List<(String, StepKind)> steps) {
    final back = widget.current == _edit;
    final states = [
      for (final (state, kind) in steps)
        if (state != _draft &&
            !state.startsWith('معتمد') &&
            (kind == StepKind.waiting || back && kind == StepKind.done))
          state,
    ];
    final first = _told.where((move) => move.from == _draft).firstOrNull?.to;
    return back
        ? states.skip(math.max(0, states.indexOf(first ?? '')))
        : states;
  }

  @override
  Widget build(BuildContext context) {
    final steps = approvalPath(widget.states, widget.current, widget.origin);
    if (steps.isEmpty) return const SizedBox.shrink();
    final past = _past(steps), rest = _rest(steps);
    // One that has ended says so in a line; a long way opens on its end.
    final keep = _approved ? 1 : _recent;
    final hidden = _all || past.length <= keep ? 0 : past.length - keep;
    final rows = [...past.skip(hidden), ...rest];
    // The pulse starts at the first one shown and ends at whoever has it.
    final here = math.max(0, rows.indexWhere((row) => row.here));
    final arrival = math.min(0.5, 0.17 * here);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'مسار الاعتماد',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                if (hidden > 0 || _all)
                  TextButton(
                    onPressed: () => setState(() => _all = !_all),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(_all ? 'إخفاء السجل' : 'عرض السجل كاملًا'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          AnimatedSize(
            duration: _still ? Duration.zero : foldStyle.duration!,
            curve: foldStyle.curve!,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, row) in rows.indexed)
                  _Arriving(
                    key: ValueKey((i + hidden, row.title, row.note)),
                    after: _still ? null : i,
                    child: _row(
                      row,
                      i,
                      arrival: arrival,
                      step: here == 0 ? 0 : arrival / here,
                      above: i == 0 ? null : rows[i - 1],
                      below: rows.elementAtOrNull(i + 1),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    _Row row,
    int i, {
    required double arrival,
    required double step,
    required _Row? above,
    required _Row? below,
  }) {
    final color = _color(row.kind);
    final waiting = row.kind == StepKind.waiting;
    final live = !_still && !_ended;
    // Half the way between two people: walked, with the pulse on it from
    // [from] on, or still to come, in dashes that move ahead.
    Widget line(_Row? other, {required bool walked, required double from}) =>
        Expanded(
          child: other == null
              ? const SizedBox.shrink()
              : CustomPaint(
                  size: const Size(14, double.infinity),
                  painter: _LinePainter(
                    walked: walked,
                    from: from,
                    length: step / 2,
                    beat: live ? _beat : null,
                  ),
                ),
        );
    return Semantics(
      container: true,
      label: '${row.title}، ${row.note}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: row.here ? color.withValues(alpha: 0.09) : null,
          borderRadius: BorderRadius.circular(AppRadius.field),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Column(
                    children: [
                      line(above, walked: !waiting, from: step * (i - 0.5)),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: _face(
                          row,
                          color,
                          at: waiting ? null : step * i,
                          arrival: arrival,
                        ),
                      ),
                      line(
                        below,
                        walked: below?.kind != StepKind.waiting,
                        from: step * i,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.title,
                          style: TextStyle(
                            fontSize: row.here ? 15 : 14,
                            fontWeight: waiting
                                ? FontWeight.w600
                                : FontWeight.w800,
                            color: waiting
                                ? AppColors.midGray
                                : AppColors.black,
                          ),
                        ),
                        Text(
                          row.note,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: row.here
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: row.here || row.kind == StepKind.edit
                                ? color
                                : AppColors.midGray,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The person's picture, or the first letters, with what was done on it.
  /// It swells as the pulse passes, [at] that part of a beat.
  Widget _face(
    _Row row,
    Color color, {
    required double? at,
    required double arrival,
  }) {
    final person = row.people.firstOrNull;
    final picture = widget.pictures[person];
    final letters = _letters(person);
    final waiting = row.kind == StepKind.waiting;
    final solid = row.here && !_ended;
    final size = row.here ? 44.0 : 38.0;
    final badge = switch (row.kind) {
      StepKind.done || StepKind.approved => Icons.check_rounded,
      StepKind.refused => Icons.close_rounded,
      StepKind.edit when !row.here || _ended => Icons.edit_rounded,
      _ => null,
    };
    Widget face = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: waiting
            ? AppColors.lightGray
            : solid
            ? color
            : Color.lerp(AppColors.white, color, 0.14),
        shape: BoxShape.circle,
        border: solid ? Border.all(color: color, width: 2) : null,
        image: picture == null
            ? null
            : DecorationImage(
                image: MemoryImage(picture),
                fit: BoxFit.cover,
                opacity: waiting ? 0.6 : 1,
              ),
      ),
      child: picture != null
          ? null
          : letters == null
          ? Icon(
              waiting || row.kind == StepKind.current
                  ? Icons.person_rounded
                  : badge ?? Icons.person_rounded,
              size: size * 0.5,
              color: solid ? AppColors.on(color) : color,
            )
          : Text(
              letters,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                color: solid ? AppColors.on(color) : color,
                fontSize: size * 0.32,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
    if (badge != null && (picture != null || letters != null)) {
      face = Stack(
        clipBehavior: Clip.none,
        children: [
          face,
          PositionedDirectional(
            end: -5,
            bottom: -3,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.white, width: 1.5),
              ),
              child: Icon(badge, size: 11, color: AppColors.white),
            ),
          ),
        ],
      );
    }
    if (_still || _ended || at == null) return face;
    final swelling = AnimatedBuilder(
      animation: _beat,
      builder: (_, child) {
        final t = ((_beat.value - at) / 0.22).clamp(0.0, 1.0);
        return Transform.scale(
          scale: 1 + (solid ? 0.1 : 0.06) * math.sin(math.pi * t),
          child: child,
        );
      },
      child: face,
    );
    return RepaintBoundary(
      child: solid
          ? CustomPaint(
              painter: _HaloPainter(color, _beat, arrival),
              child: swelling,
            )
          : swelling,
    );
  }

  /// The first letters of somebody's name.
  static String? _letters(String? person) {
    final letters = (person ?? '')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word.characters.first)
        .join(' ');
    return letters.isEmpty ? null : letters;
  }
}

/// Comes in after those above it, once.
class _Arriving extends StatelessWidget {
  const _Arriving({required this.after, required this.child, super.key});

  /// How many come before it; null to be there at once.
  final int? after;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final after = this.after;
    if (after == null) return child;
    final wait = 110 * after, all = wait + 380;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: all),
      curve: Interval(wait / all, 1, curve: Curves.easeOutCubic),
      builder: (_, at, child) => Opacity(
        opacity: at,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - at)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Half the line between two people.
class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.walked,
    required this.from,
    required this.length,
    required this.beat,
  }) : super(repaint: beat);

  final bool walked;

  /// When in a beat the pulse enters this line, and how long it stays.
  final double from, length;

  /// Null when nothing moves.
  final Animation<double>? beat;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2, end = size.height;
    final beat = this.beat;
    canvas.clipRect(Rect.fromLTRB(-4, 0, size.width + 4, end));
    final pen = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    if (!walked) {
      // A whole number of steps in a beat, so that it never jumps.
      const gap = 7.0;
      pen.color = AppColors.midGray.withValues(alpha: 0.45);
      final shift = (beat?.value ?? 0) * 4 % 1 * gap;
      for (var y = shift - gap; y < end; y += gap) {
        canvas.drawLine(Offset(x, y), Offset(x, y + 2.5), pen);
      }
      return;
    }
    pen.color = AppColors.success.withValues(alpha: 0.35);
    canvas.drawLine(Offset(x, 0), Offset(x, end), pen);
    if (beat == null || length <= 0) return;
    // A light with a tail behind it, which leaves the line after it.
    final head = (beat.value - from) / length * end;
    const tail = 22.0;
    if (head < 0 || head - tail > end) return;
    final top = Offset(x, head - tail), tip = Offset(x, head);
    canvas.drawLine(
      top,
      tip,
      Paint()
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.success.withValues(alpha: 0), AppColors.success],
        ).createShader(Rect.fromPoints(top, tip.translate(1, 0))),
    );
    canvas.drawCircle(
      tip,
      6.5,
      Paint()..color = AppColors.success.withValues(alpha: 0.25),
    );
    canvas.drawCircle(tip, 3.8, Paint()..color = AppColors.success);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.walked != walked ||
      old.from != from ||
      old.length != length ||
      old.beat != beat;
}

/// Two rings that leave whoever has the document, one after the other, once
/// the pulse has reached them.
class _HaloPainter extends CustomPainter {
  _HaloPainter(this.color, this.beat, this.arrival) : super(repaint: beat);

  final Color color;
  final Animation<double> beat;
  final double arrival;

  @override
  void paint(Canvas canvas, Size size) {
    for (final late in const [0.0, 0.13]) {
      final at = (beat.value - arrival - late) / 0.36;
      if (at <= 0 || at >= 1) continue;
      canvas.drawCircle(
        size.center(Offset.zero),
        size.width / 2 + 13 * Curves.easeOut.transform(at),
        Paint()..color = color.withValues(alpha: 0.32 * (1 - at)),
      );
    }
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.color != color || old.arrival != arrival;
}
