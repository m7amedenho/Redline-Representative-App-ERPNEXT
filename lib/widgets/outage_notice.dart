import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';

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
                ExcludeSemantics(
                  child: SizedBox(
                    height: 150,
                    child: CustomPaint(painter: OutagePainter()),
                  ),
                ),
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
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.black,
                    foregroundColor: AppColors.white,
                  ),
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

/// A phone holding the record, a broken line, and a server that is off.
@visibleForTesting
class OutagePainter extends CustomPainter {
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
    Paint fill(Color color) => Paint()..color = color;
    Paint line(Color color, [double width = 3]) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    RRect box(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));

    canvas.drawOval(
      const Rect.fromLTWH(10, 126, 260, 16),
      fill(AppColors.lightGray),
    );

    // The server, its lights out.
    for (var i = 0; i < 3; i++) {
      final y = 26.0 + i * 36;
      canvas.drawRRect(box(22, y, 84, 30, 7), fill(const Color(0xFFE3E5E8)));
      canvas.drawRRect(box(22, y, 84, 30, 7), line(const Color(0xFF9AA0A6), 2));
      canvas.drawCircle(Offset(36, y + 15), 4, fill(const Color(0xFFB4B9BF)));
      canvas.drawLine(
        Offset(58, y + 15),
        Offset(94, y + 15),
        line(const Color(0xFFB4B9BF)),
      );
    }
    canvas.drawCircle(const Offset(104, 28), 15, fill(AppColors.white));
    canvas.drawCircle(const Offset(104, 28), 12.5, fill(accent));
    canvas.drawLine(
      const Offset(99.5, 23.5),
      const Offset(108.5, 32.5),
      line(AppColors.white),
    );
    canvas.drawLine(
      const Offset(108.5, 23.5),
      const Offset(99.5, 32.5),
      line(AppColors.white),
    );

    // The line between them, broken in the middle.
    for (final x in [116.0, 128.0, 164.0, 176.0]) {
      canvas.drawLine(
        Offset(x, 78),
        Offset(x + 6, 78),
        line(AppColors.midGray),
      );
    }
    canvas.drawLine(const Offset(144, 68), const Offset(150, 77), line(accent));
    canvas.drawLine(const Offset(150, 77), const Offset(145, 80), line(accent));
    canvas.drawLine(const Offset(145, 80), const Offset(152, 90), line(accent));

    // The phone, with the record kept on it.
    canvas.drawRRect(box(194, 16, 62, 116, 11), fill(AppColors.black));
    canvas.drawRRect(box(199, 24, 52, 98, 6), fill(AppColors.white));
    canvas.drawRRect(box(206, 34, 38, 44, 5), fill(AppColors.lightGray));
    for (final (y, end) in [(44.0, 238.0), (54.0, 238.0), (64.0, 226.0)]) {
      canvas.drawLine(Offset(212, y), Offset(end, y), line(AppColors.midGray));
    }
    // Waiting its turn.
    canvas.drawCircle(const Offset(225, 100), 13, fill(AppColors.success));
    canvas.drawLine(
      const Offset(225, 100),
      const Offset(225, 92.5),
      line(AppColors.white, 2.5),
    );
    canvas.drawLine(
      const Offset(225, 100),
      const Offset(230.5, 103),
      line(AppColors.white, 2.5),
    );
  }

  @override
  bool shouldRepaint(OutagePainter oldDelegate) => false;
}
