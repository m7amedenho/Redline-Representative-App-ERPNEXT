import 'dart:io';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import 'drawing_loop.dart';

/// Tells the user, over whatever screen is open, that what they have just
/// recorded is kept on the phone and waits for the server.
///
/// It is drawn above the navigator instead of being a dialog: forms close
/// themselves right after saving, and would close the dialog in its place.
class OutageNotice extends StatefulWidget {
  const OutageNotice({super.key, required this.child, required this.onQueue});

  final Widget child;

  /// Opens the list of what is waiting.
  final VoidCallback onQueue;

  /// null while hidden, else whether the phone itself has no network.
  static final _shown = ValueNotifier<bool?>(null);

  static bool _asking = false;

  /// Shows the notice only when it is certain: the phone has no network at
  /// all, or the internet answers quickly and the server does not, twice.
  /// A weak signal shows nothing; the screen's own short line has already
  /// said that the record is kept and will be sent.
  static Future<void> show() async {
    if (_asking || _shown.value != null) return;
    _asking = true;
    try {
      final noNetwork = await outage(
        network: _hasNetwork,
        internet: _internetAnswers,
        server: () => ErpService.ping(timeout: const Duration(seconds: 10)),
      );
      if (noNetwork != null) showFor(noNetwork: noNetwork);
    } finally {
      _asking = false;
    }
  }

  /// true: no network; false: the server is down; null: neither is certain.
  @visibleForTesting
  static Future<bool?> outage({
    required Future<bool> Function() network,
    required Future<bool> Function() internet,
    required Future<bool> Function() server,
  }) async {
    if (!await network()) return true;
    for (var i = 0; i < 2; i++) {
      final [reached, quick] = await Future.wait([server(), internet()]);
      if (reached || !quick) return null;
    }
    return false;
  }

  static Future<bool> _hasNetwork() async {
    try {
      final kinds = await Connectivity().checkConnectivity().timeout(
        const Duration(seconds: 2),
      );
      return kinds.any((kind) => kind != ConnectivityResult.none);
    } catch (_) {
      return true;
    }
  }

  /// Opens a connection to a public address and closes it; nothing is sent.
  static Future<bool> _internetAnswers() async {
    for (final host in ['1.1.1.1', '8.8.8.8']) {
      try {
        final socket = await Socket.connect(
          host,
          443,
          timeout: const Duration(seconds: 2),
        );
        socket.destroy();
        return true;
      } catch (_) {
        // The other one, then.
      }
    }
    return false;
  }

  @visibleForTesting
  static void showFor({required bool noNetwork}) => _shown.value = noNetwork;

  static void hide() => _shown.value = null;

  @override
  State<OutageNotice> createState() => _OutageNoticeState();
}

class _OutageNoticeState extends State<OutageNotice>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Before the router below adds its own, so Back closes this first.
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    if (OutageNotice._shown.value == null) return false;
    OutageNotice.hide();
    return true;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool?>(
    valueListenable: OutageNotice._shown,
    child: widget.child,
    builder: (context, noNetwork, child) => Stack(
      children: [
        child!,
        if (noNetwork != null) ...[
          const ModalBarrier(dismissible: false, color: Color(0x99000000)),
          Center(
            child: _Card(noNetwork: noNetwork, onQueue: widget.onQueue),
          ),
        ],
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.noNetwork, required this.onQueue});

  final bool noNetwork;
  final VoidCallback onQueue;

  @override
  Widget build(BuildContext context) => SafeArea(
    minimum: const EdgeInsets.all(20),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: Material(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.card),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const DrawingLoop(height: 150, painter: OutagePainter.new),
                const SizedBox(height: 16),
                Text(
                  noNetwork
                      ? 'لا يوجد اتصال بالإنترنت'
                      : 'تعذّر الاتصال بالخادم',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'حُفظ التسجيل على هذا الهاتف وأُضيف إلى قائمة الانتظار، '
                  'وسيُرسل إلى الخادم تلقائيًا بعد عودة الاتصال، '
                  'حتى إن أغلقت التطبيق، ويصلك إشعار عند اكتمال الإرسال.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, height: 1.7),
                ),
                const SizedBox(height: 8),
                const Text(
                  'لا يلزم إعادة التسجيل، ويُرجى عدم حذف التطبيق قبل اكتمال الإرسال.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.6,
                    color: AppColors.midGray,
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  onPressed: OutageNotice.hide,
                  child: const Text('حسنًا'),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () {
                    OutageNotice.hide();
                    onQueue();
                  },
                  child: const Text('عرض قائمة الانتظار'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A phone holding the record, a broken line, and a server that is off. Drawn
/// from the server to the phone as [t] goes from 0 to 1.
@visibleForTesting
class OutagePainter extends CustomPainter {
  const OutagePainter(this.t, [this.beat = 0]);

  final double t;
  final double beat;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 280.0, height = 150.0;
    final scale = (size.width / width).clamp(0.0, size.height / height);
    canvas.translate(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    canvas.scale(scale);

    final accent = AppColors.accent;
    double part(double from, double to) =>
        ((t - from) / (to - from)).clamp(0.0, 1.0);
    Paint fill(Color color, [double shown = 1]) =>
        Paint()..color = color.withValues(alpha: shown);
    Paint line(Color color, [double width = 3]) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    RRect box(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
    void outline(RRect shape, Paint paint, double shown) {
      if (shown == 0) return;
      for (final metric in (Path()..addRRect(shape)).computeMetrics()) {
        canvas.drawPath(metric.extractPath(0, metric.length * shown), paint);
      }
    }

    void stroke(Offset a, Offset b, Paint paint, double shown) {
      if (shown > 0) canvas.drawLine(a, Offset.lerp(a, b, shown)!, paint);
    }

    void mark(Offset at, double size, VoidCallback paint) {
      if (size == 0) return;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.scale(size);
      paint();
      canvas.restore();
    }

    canvas.drawOval(
      const Rect.fromLTWH(10, 126, 260, 16),
      fill(AppColors.lightGray),
    );

    // The server, its lights out.
    for (var i = 0; i < 3; i++) {
      final y = 26.0 + i * 36;
      final shown = part(0.1 * i, 0.35 + 0.1 * i);
      final shape = box(22, y, 84, 30, 7);
      canvas.drawRRect(shape, fill(const Color(0xFFE3E5E8), shown));
      outline(shape, line(const Color(0xFF9AA0A6), 2), shown);
      canvas.drawCircle(
        Offset(36, y + 15),
        4 * shown,
        fill(const Color(0xFFB4B9BF)),
      );
      stroke(
        Offset(58, y + 15),
        Offset(94, y + 15),
        line(const Color(0xFFB4B9BF)),
        shown,
      );
    }

    // The line between them: what is sent stops at the break.
    for (final (i, x) in [116.0, 128.0, 164.0, 176.0].indexed) {
      final lit = ((beat * 5) % 1 * 4).floor() == 3 - i;
      stroke(
        Offset(x, 78),
        Offset(x + 6, 78),
        line(lit && i > 1 ? AppColors.success : AppColors.midGray),
        part(0.4 + 0.05 * i, 0.5 + 0.05 * i),
      );
    }
    final spark = line(accent, 3 * pulse(beat * 2));
    stroke(
      const Offset(144, 68),
      const Offset(150, 77),
      spark,
      part(0.55, 0.6),
    );
    stroke(
      const Offset(150, 77),
      const Offset(145, 80),
      spark,
      part(0.6, 0.65),
    );
    stroke(
      const Offset(145, 80),
      const Offset(152, 90),
      spark,
      part(0.65, 0.7),
    );

    // The phone, with the record kept on it.
    final phone = part(0.3, 0.7);
    canvas.drawRRect(box(199, 24, 52, 98, 6), fill(AppColors.white, phone));
    canvas.drawRRect(box(206, 34, 38, 44, 5), fill(AppColors.lightGray, phone));
    outline(box(196.5, 20, 57, 108, 9), line(AppColors.black, 6), phone);
    for (final (i, (y, end)) in [
      (44.0, 238.0),
      (54.0, 238.0),
      (64.0, 226.0),
    ].indexed) {
      stroke(
        Offset(212, y),
        Offset(end, y),
        line(AppColors.midGray),
        part(0.5 + 0.08 * i, 0.65 + 0.08 * i),
      );
    }

    // Waiting its turn: the clock goes round.
    mark(const Offset(225, 100), part(0.7, 0.9), () {
      canvas.drawCircle(Offset.zero, 13, fill(AppColors.success));
      final white = line(AppColors.white, 2.5);
      for (final (length, turns, from) in [(7.5, 4, 0.0), (6.0, 1, 0.33)]) {
        final angle = (from + beat * turns) * 2 * math.pi;
        canvas.drawLine(
          Offset.zero,
          Offset(math.sin(angle), -math.cos(angle)) * length,
          white,
        );
      }
    });
    mark(const Offset(104, 28), part(0.75, 1) * pulse(beat), () {
      canvas.drawCircle(Offset.zero, 15, fill(AppColors.white));
      canvas.drawCircle(Offset.zero, 12.5, fill(accent));
      final white = line(AppColors.white);
      canvas.drawLine(const Offset(-4.5, -4.5), const Offset(4.5, 4.5), white);
      canvas.drawLine(const Offset(4.5, -4.5), const Offset(-4.5, 4.5), white);
    });
  }

  @override
  bool shouldRepaint(OutagePainter old) => old.t != t || old.beat != beat;
}
