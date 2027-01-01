import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/money.dart';

/// Said by red_app.mobile_expenses when the treasury holds less than asked.
bool isLowBalance(String? serverMessage) =>
    serverMessage?.contains('الرصيد لا يسمح') ?? false;

/// Tells that [treasury] does not hold [amount]. True when the user wants to
/// take it from another one. [balance] is null when only the server knows it.
Future<bool> showLowBalance(
  BuildContext context, {
  required String treasury,
  required num amount,
  num? balance,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          LowBalanceCard(treasury: treasury, amount: amount, balance: balance),
    ) ??
    false;

class LowBalanceCard extends StatelessWidget {
  const LowBalanceCard({
    super.key,
    required this.treasury,
    required this.amount,
    this.balance,
  });

  final String treasury;
  final num amount;
  final num? balance;

  @override
  Widget build(BuildContext context) {
    final balance = this.balance;
    return Dialog(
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
              ExcludeSemantics(
                child: SizedBox(
                  height: 140,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, t, _) =>
                        CustomPaint(painter: EmptyWalletPainter(t)),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'عفوًا، الرصيد لا يسمح',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'لا يمكن تسجيل مصروف يزيد على رصيد الخزنة.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, height: 1.7),
              ),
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
                    _line('الخزنة', treasury),
                    if (balance != null)
                      _line('الرصيد المتاح', formatMoney(balance, 2)),
                    _line('المبلغ المطلوب', formatMoney(amount, 2)),
                    if (balance != null)
                      _line(
                        'العجز',
                        formatMoney(amount - balance, 2),
                        color: AppColors.danger,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.black,
                  foregroundColor: AppColors.white,
                ),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('اختيار خزنة أخرى'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('تعديل المبلغ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _line(String label, String value, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.midGray, fontSize: 13),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}

/// An open wallet with nothing in it. It is drawn as [t] goes from 0 to 1:
/// the outline first, then the mark that refuses.
class EmptyWalletPainter extends CustomPainter {
  const EmptyWalletPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 220.0, height = 140.0;
    final scale = (size.width / width).clamp(0.0, size.height / height);
    canvas.translate(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    canvas.scale(scale);

    final outline = (t / 0.7).clamp(0.0, 1.0);
    final mark = ((t - 0.6) / 0.4).clamp(0.0, 1.0);
    Paint fill(Color color) => Paint()..color = color;
    Paint line(Color color, [double width = 3.5]) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width;
    void draw(Path path, Paint paint) {
      for (final part in path.computeMetrics()) {
        canvas.drawPath(part.extractPath(0, part.length * outline), paint);
      }
    }

    canvas.drawOval(
      const Rect.fromLTWH(30, 120, 160, 14),
      fill(AppColors.lightGray),
    );

    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(48, 44, 124, 80),
      const Radius.circular(14),
    );
    final flap = Path()
      ..moveTo(54, 50)
      ..lineTo(132, 20)
      ..quadraticBezierTo(146, 16, 148, 30)
      ..lineTo(150, 44);
    canvas.drawRRect(
      body,
      fill(AppColors.lightGray.withValues(alpha: outline)),
    );
    draw(flap, line(AppColors.black));
    draw(Path()..addRRect(body), line(AppColors.black));
    final clasp = RRect.fromRectAndRadius(
      const Rect.fromLTWH(136, 72, 44, 26),
      const Radius.circular(13),
    );
    canvas.drawRRect(clasp, fill(AppColors.white.withValues(alpha: outline)));
    draw(Path()..addRRect(clasp), line(AppColors.black));
    canvas.drawCircle(
      const Offset(150, 85),
      4 * outline,
      fill(AppColors.midGray),
    );

    // Where the notes would be.
    for (final (x, y) in [(70.0, 70.0), (70.0, 84.0), (70.0, 98.0)]) {
      for (var i = 0; i < 4; i++) {
        canvas.drawLine(
          Offset(x + i * 13, y),
          Offset(x + i * 13 + 6, y),
          line(AppColors.midGray.withValues(alpha: 0.5 * outline), 2.5),
        );
      }
    }

    if (mark == 0) return;
    canvas.save();
    canvas.translate(52, 44);
    canvas.scale(mark);
    canvas.drawCircle(Offset.zero, 20, fill(AppColors.white));
    canvas.drawCircle(Offset.zero, 16.5, fill(AppColors.accent));
    canvas.drawLine(
      const Offset(-6, -6),
      const Offset(6, 6),
      line(AppColors.white),
    );
    canvas.drawLine(
      const Offset(6, -6),
      const Offset(-6, 6),
      line(AppColors.white),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(EmptyWalletPainter oldDelegate) => oldDelegate.t != t;
}
