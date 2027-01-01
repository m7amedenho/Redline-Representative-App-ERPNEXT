import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../services/secure_store.dart';
import '../theme/app_theme.dart';
import 'update_gate.dart';

/// When to ask for a rating: after the app was opened on [_after] different
/// days, and again [_later] after "remind me later". Never again once the
/// store was opened or the user refused. Kept for the phone, not the account.
abstract final class RatingRequest {
  static const _key = 'red_erp_rating';
  static const _after = 10;
  static const _later = Duration(days: 14);

  @visibleForTesting
  static SecureStore store = const RealSecureStore();
  @visibleForTesting
  static bool onAndroid = Platform.isAndroid;
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static Future<Map<String, dynamic>> _read() async {
    try {
      final saved = await store.read(_key);
      if (saved != null) return jsonDecode(saved) as Map<String, dynamic>;
    } catch (_) {}
    return {};
  }

  static Future<void> _write(Map<String, dynamic> state) async {
    try {
      await store.write(_key, jsonEncode(state));
    } catch (_) {}
  }

  /// Counts today, and tells whether to ask.
  static Future<bool> isDue() async {
    if (!onAndroid) return false;
    final state = await _read();
    if (state['done'] == true) return false;
    final today = now().toIso8601String().substring(0, 10);
    final days = state['days'] is int ? state['days'] as int : 0;
    if (state['last'] != today) {
      state['last'] = today;
      state['days'] = days + 1;
      await _write(state);
    }
    if ((state['days'] as int) < _after) return false;
    final next = DateTime.tryParse('${state['next']}');
    return next == null || !now().isBefore(next);
  }

  static Future<void> later() async =>
      _write({...await _read(), 'next': now().add(_later).toIso8601String()});

  static Future<void> done() async => _write({'done': true});
}

/// A card that floats over the home screen without stopping the work.
class RatingCard extends StatefulWidget {
  const RatingCard({super.key, this.updates = const AppUpdates()});

  final AppUpdates updates;

  @override
  State<RatingCard> createState() => _RatingCardState();
}

class _RatingCardState extends State<RatingCard> {
  bool _shown = false;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!await RatingRequest.isDue() || !mounted) return;
    // After the screen has settled, not together with it.
    _wait = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  Future<void> _rate() async {
    try {
      await widget.updates.openStore();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('تعذّر فتح Google Play.')));
      return;
    }
    await RatingRequest.done();
    _hide();
  }

  void _hide() {
    if (mounted) setState(() => _shown = false);
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 350),
    transitionBuilder: (child, animation) => SlideTransition(
      position: Tween(
        begin: const Offset(0, 0.4),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
      child: FadeTransition(opacity: animation, child: child),
    ),
    child: !_shown ? const SizedBox.shrink() : _card(),
  );

  Widget _card() => Material(
    color: AppColors.white,
    elevation: 12,
    shadowColor: Colors.black.withValues(alpha: 0.35),
    borderRadius: BorderRadius.circular(AppRadius.card),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 5; i++)
                  const Icon(
                    Icons.star_rounded,
                    size: 32,
                    color: Color(0xFFF2A900),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'هل ترغب في تقييم التطبيق؟',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'يساعدنا تقييمك على تطوير الخدمة وتحسينها.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.midGray, fontSize: 13),
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: _rate,
            child: const Text('التقييم على Google Play'),
          ),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () {
                    _hide();
                    unawaited(RatingRequest.later());
                  },
                  child: const Text('التذكير لاحقًا'),
                ),
              ),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.midGray,
                  ),
                  onPressed: () {
                    _hide();
                    unawaited(RatingRequest.done());
                  },
                  child: const Text('عدم الإظهار مجددًا'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
