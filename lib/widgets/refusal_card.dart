import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import 'drawing_loop.dart';

/// Why something was refused; each has a title and a drawing of its own.
enum Refusal {
  limit('تجاوز سقف الدين'),
  noLimit('لا يوجد سقف دين معتمد'),
  location('الموقع مطلوب'),
  number('الرقم مستخدم من قبل'),
  stock('الكمية غير متاحة'),
  permission('غير مسموح'),
  returned('مطلوب تعديل المستند'),
  other('لم تُقبل العملية');

  const Refusal(this.title);

  final String title;

  /// What [message] of the server is about.
  static Refusal of(String message) {
    final text = message.toLowerCase();
    bool has(List<String> words) => words.any(text.contains);
    if (has(['ليس له سقف دين', 'no approved credit limit'])) return noLimit;
    if (has(['سقف الدين', 'حد الائتمان', 'credit limit'])) return limit;
    if (has(['gps', 'بدون الموقع'])) return location;
    if (has(['already used', 'مستخدم'])) return number;
    if (has(['المخزون', 'الكمية', 'negative stock', 'units of'])) return stock;
    if (has(['صلاحي', 'نطاقك', 'غير مخصصة', 'permission'])) return permission;
    return other;
  }
}

/// Shows what the server refused. False when it did not refuse: a lost
/// connection has a notice of its own.
bool showServerRefusal(
  BuildContext context,
  Object error, {
  (String, VoidCallback)? Function(Refusal kind)? action,
}) {
  if (error is! ErpException || !error.serverRejected || error.sessionExpired) {
    return false;
  }
  final kind = Refusal.of(error.message);
  unawaited(
    showRefusal(
      context,
      kind: kind,
      message: error.message,
      action: action?.call(kind),
    ),
  );
  return true;
}

/// True when the user took the [action], which runs after the card is gone.
Future<bool> showRefusal(
  BuildContext context, {
  required Refusal kind,
  required String message,
  List<(String, String)> lines = const [],
  (String, VoidCallback)? action,
}) async {
  final taken = await showDialog<bool>(
    context: context,
    builder: (_) => RefusalCard(
      kind: kind,
      message: message,
      lines: lines,
      action: action?.$1,
    ),
  );
  if (taken == true) action?.$2();
  return taken == true;
}

class RefusalCard extends StatelessWidget {
  const RefusalCard({
    super.key,
    required this.kind,
    required this.message,
    this.lines = const [],
    this.action,
  });

  final Refusal kind;
  final String message;
  final List<(String, String)> lines;
  final String? action;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: AppColors.white,
    insetPadding: const EdgeInsets.all(20),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RefusalDrawing(kind),
            const SizedBox(height: 14),
            Text(
              kind.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 1.7),
            ),
            if (kind == Refusal.noLimit) ...[
              const SizedBox(height: 8),
              const Text(
                'للبيع النقدي: سجّل التحصيل أولًا، ثم أنشئ الفاتورة واختر خصم الدفعة المقدمة منها.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.7,
                  color: AppColors.midGray,
                ),
              ),
            ],
            if (lines.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.lightGray,
                  borderRadius: BorderRadius.circular(AppRadius.field),
                ),
                child: Column(
                  children: [
                    for (final (label, value) in lines)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                style: const TextStyle(
                                  color: AppColors.midGray,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              value,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(action != null),
              child: Text(action ?? 'حسنًا'),
            ),
            if (action != null) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('رجوع'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Over a document that was refused or sent back.
class RefusedDocument extends StatelessWidget {
  const RefusedDocument(this.state, {super.key});

  final Object? state;

  static const _states = {
    'مرفوض': (Refusal.other, 'رُفض هذا المستند', 'لن يُستكمل اعتماده.'),
    'مطلوب تعديل': (
      Refusal.returned,
      'مطلوب تعديل المستند',
      'عدّل المطلوب، ثم أعد إرساله للاعتماد.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final shown = _states[state];
    if (shown == null) return const SizedBox.shrink();
    final (kind, title, text) = shown;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        children: [
          RefusalDrawing(kind, height: 110),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.midGray, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// Draws itself over and over: the lines first, then the mark that refuses.
class RefusalDrawing extends StatelessWidget {
  const RefusalDrawing(this.kind, {super.key, this.height = 140});

  final Refusal kind;
  final double height;

  @override
  Widget build(BuildContext context) => DrawingLoop(
    height: height,
    painter: (t, beat) => RefusalPainter(kind, t, beat),
  );
}

class RefusalPainter extends CustomPainter {
  const RefusalPainter(this.kind, this.t, [this.beat = 0]);

  final Refusal kind;
  final double t;
  final double beat;

  static Paint _fill(Color color) => Paint()..color = color;

  static Paint _line(Color color, [double width = 3.5]) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = width;

  static Path _box(double x, double y, double w, double h, [double r = 8]) =>
      Path()..addRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
      );

  static Path _poly(List<(double, double)> points, {bool close = false}) {
    final path = Path()..moveTo(points.first.$1, points.first.$2);
    for (final (x, y) in points.skip(1)) {
      path.lineTo(x, y);
    }
    if (close) path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const width = 220.0, height = 140.0;
    final scale = math.min(size.width / width, size.height / height);
    canvas.translate(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    canvas.scale(scale);
    final mark = ((t - 0.72) / 0.28).clamp(0.0, 1.0);

    /// Draws [path] while t goes over [from]..[to], filling it behind.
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
        canvas.drawPath(path, _fill(inside.withValues(alpha: inside.a * part)));
      }
      for (final metric in path.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * part),
          _line(color, thick),
        );
      }
    }

    canvas.drawOval(
      const Rect.fromLTWH(30, 122, 160, 13),
      _fill(AppColors.lightGray),
    );
    const gray = AppColors.midGray, soft = AppColors.lightGray;
    final accent = AppColors.accent;
    var at = const Offset(162, 38);

    switch (kind) {
      case Refusal.limit:
        // Coins piled up past the line.
        for (var i = 0; i < 6; i++) {
          draw(
            _box(82, 110 - i * 15, 56, 13, 6.5),
            from: i * 0.09,
            to: 0.2 + i * 0.09,
            inside: i < 4 ? soft : accent.withValues(alpha: 0.18),
            color: i < 4 ? AppColors.black : accent,
          );
        }
        for (var i = 0; i < 9; i++) {
          draw(
            _poly([(40.0 + i * 16, 61), (48.0 + i * 16, 61)]),
            from: 0.3 + i * 0.03,
            to: 0.45 + i * 0.03,
            color: accent,
            thick: 3,
          );
        }
        at = const Offset(160, 34);
      case Refusal.noLimit:
        draw(_box(44, 36, 126, 80, 12), inside: soft);
        draw(_poly([(44, 60), (170, 60)]), from: 0.25, to: 0.6, thick: 9);
        draw(_box(58, 76, 26, 18, 4), from: 0.3, inside: AppColors.white);
        for (final (x, y) in [(96.0, 84.0), (116.0, 84.0), (58.0, 105.0)]) {
          draw(_poly([(x, y), (x + 12, y)]), from: 0.4, color: gray, thick: 3);
        }
        at = const Offset(166, 38);
      case Refusal.location:
        draw(
          _poly([
            (36, 100),
            (78, 84),
            (120, 100),
            (164, 84),
            (184, 92),
            (184, 124),
            (36, 124),
          ], close: true),
          inside: soft,
          color: gray,
          thick: 2.5,
        );
        final pin = Path()
          ..moveTo(108, 106)
          ..cubicTo(98, 84, 78, 72, 78, 48)
          ..arcToPoint(const Offset(138, 48), radius: const Radius.circular(30))
          ..cubicTo(138, 72, 118, 84, 108, 106)
          ..close();
        draw(pin, from: 0.1, inside: AppColors.white);
        draw(
          Path()..addOval(
            Rect.fromCircle(center: const Offset(108, 48), radius: 11),
          ),
          from: 0.35,
          color: accent,
        );
        at = const Offset(146, 30);
      case Refusal.number:
        // The same paper twice.
        for (final (x, y, from) in [(98.0, 18.0, 0.0), (58.0, 32.0, 0.2)]) {
          final paper = Path()
            ..moveTo(x, y)
            ..lineTo(x + 64, y)
            ..lineTo(x + 64, y + 86);
          for (var i = 0; i < 4; i++) {
            paper
              ..lineTo(x + 56 - i * 16, y + 78)
              ..lineTo(x + 48 - i * 16, y + 86);
          }
          paper.close();
          draw(paper, from: from, inside: AppColors.white);
          draw(
            _poly([(x + 14, y + 20), (x + 50, y + 20)]),
            from: from + 0.2,
            color: accent,
            thick: 5,
          );
          for (final dy in [38.0, 52.0]) {
            draw(
              _poly([(x + 14, y + dy), (x + 44, y + dy)]),
              from: from + 0.3,
              color: gray,
              thick: 3,
            );
          }
        }
        at = const Offset(160, 34);
      case Refusal.stock:
        // An open box with nothing in it.
        draw(
          _poly([(62, 64), (110, 80), (110, 124), (62, 106)], close: true),
          inside: soft,
        );
        draw(
          _poly([(158, 64), (110, 80), (110, 124), (158, 106)], close: true),
          from: 0.1,
          inside: AppColors.white,
        );
        draw(
          _poly([(62, 64), (110, 50), (158, 64)]),
          from: 0.2,
          color: gray,
          thick: 2.5,
        );
        draw(_poly([(62, 64), (44, 48), (94, 34), (110, 50)]), from: 0.3);
        draw(_poly([(158, 64), (176, 48), (126, 34), (110, 50)]), from: 0.35);
        at = const Offset(110, 24);
      case Refusal.permission:
        draw(
          Path()
            ..moveTo(84, 62)
            ..lineTo(84, 44)
            ..arcToPoint(
              const Offset(136, 44),
              radius: const Radius.circular(26),
            )
            ..lineTo(136, 62),
          thick: 6,
        );
        draw(_box(66, 62, 88, 60, 12), from: 0.2, inside: soft);
        draw(
          Path()..addOval(
            Rect.fromCircle(center: const Offset(110, 86), radius: 7),
          ),
          from: 0.45,
          inside: AppColors.black,
        );
        draw(_poly([(110, 92), (110, 106)]), from: 0.5, thick: 5);
        at = const Offset(156, 58);
      case Refusal.returned || Refusal.other:
        draw(
          _poly([
            (66, 16),
            (126, 16),
            (148, 38),
            (148, 122),
            (66, 122),
          ], close: true),
          inside: AppColors.white,
        );
        draw(_poly([(126, 16), (126, 38), (148, 38)]), from: 0.25);
        for (final (i, end) in [(0, 132.0), (1, 132.0), (2, 112.0)]) {
          draw(
            _poly([(80, 56.0 + i * 16), (end, 56.0 + i * 16)]),
            from: 0.3 + i * 0.08,
            to: 0.6 + i * 0.05,
            color: gray,
            thick: 3,
          );
        }
        at = const Offset(148, 104);
    }

    if (mark == 0) return;
    canvas.save();
    canvas.translate(at.dx, at.dy);
    // A little past its size, then back to it.
    canvas.scale(mark * (1 + 0.35 * math.sin(mark * math.pi)) * pulse(beat));
    canvas.drawCircle(Offset.zero, 21, _fill(AppColors.white));
    canvas.drawCircle(
      Offset.zero,
      17.5,
      _fill(kind == Refusal.returned ? AppColors.warning : accent),
    );
    final white = _line(AppColors.white);
    if (kind == Refusal.returned) {
      canvas.drawPath(
        _poly([(-8, 8), (-6, 2), (4, -8), (8, -4), (-2, 6)], close: true),
        white..strokeWidth = 2.6,
      );
    } else {
      canvas.drawLine(const Offset(-6, -6), const Offset(6, 6), white);
      canvas.drawLine(const Offset(6, -6), const Offset(-6, 6), white);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(RefusalPainter old) =>
      old.t != t || old.beat != beat || old.kind != kind;
}
