import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/local_credentials.dart';
import '../theme/app_theme.dart';

const _pinLength = 4;

/// Asks for the stored PIN. Returns true when it matched. Works offline.
Future<bool> showPinEntrySheet(BuildContext context) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => const _PinSheet(mode: _PinMode.enter),
  );
  return ok ?? false;
}

/// Creates (or replaces) the PIN: enter + confirm. Returns true when saved.
Future<bool> showPinSetupSheet(BuildContext context) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => const _PinSheet(mode: _PinMode.setup),
  );
  return ok ?? false;
}

enum _PinMode { enter, setup }

class _PinSheet extends StatefulWidget {
  const _PinSheet({required this.mode});

  final _PinMode mode;

  @override
  State<_PinSheet> createState() => _PinSheetState();
}

class _PinSheetState extends State<_PinSheet> {
  String _value = '';
  String? _first;
  String? _error;
  bool _busy = false;

  String get _title {
    if (widget.mode == _PinMode.enter) return 'أدخل الرقم السري';
    return _first == null ? 'اختر رقمًا سريًا من 4 أرقام' : 'أعد إدخال الرقم السري';
  }

  Future<void> _onDigit(String d) async {
    if (_busy || _value.length >= _pinLength) return;
    setState(() {
      _value += d;
      _error = null;
    });
    if (_value.length == _pinLength) await _complete();
  }

  void _onBackspace() {
    if (_busy || _value.isEmpty) return;
    setState(() => _value = _value.substring(0, _value.length - 1));
  }

  Future<void> _complete() async {
    final pin = _value;
    if (widget.mode == _PinMode.setup) {
      if (_first == null) {
        setState(() {
          _first = pin;
          _value = '';
        });
        return;
      }
      if (_first != pin) {
        setState(() {
          _first = null;
          _value = '';
          _error = 'الرقمان غير متطابقين، حاول مرة أخرى.';
        });
        return;
      }
      setState(() => _busy = true);
      try {
        await AuthService.setPin(pin);
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _first = null;
          _value = '';
          _error = e is AuthException ? e.message : 'تعذر حفظ الرقم السري.';
        });
      }
      return;
    }

    setState(() => _busy = true);
    final check = await AuthService.verifyPin(pin);
    if (!mounted) return;
    switch (check.result) {
      case PinResult.ok:
        Navigator.of(context).pop(true);
      case PinResult.wrong:
        setState(() {
          _busy = false;
          _value = '';
          _error = 'رقم سري خاطئ. متبقي ${check.attemptsLeft} محاولات.';
        });
      case PinResult.lockedOut:
      case PinResult.notSet:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تم إيقاف الرقم السري بعد محاولات خاطئة. سجّل الدخول بكلمة المرور.',
            ),
          ),
        );
        Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.lightGray,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.pin_rounded,
                color: AppColors.accent,
                size: 28,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 20),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_pinLength, (i) {
                  final filled = i < _value.length;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    margin: const EdgeInsets.symmetric(horizontal: 9),
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? AppColors.accent : Colors.transparent,
                      border: Border.all(
                        color: filled ? AppColors.accent : AppColors.midGray,
                        width: 1.6,
                      ),
                    ),
                  );
                }),
              ),
            ),
            SizedBox(
              height: 36,
              child: Center(
                child: _error == null
                    ? null
                    : Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.accent,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
              ),
            ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 18,
                childAspectRatio: 1.7,
                children: [
                  for (final d in ['1', '2', '3', '4', '5', '6', '7', '8', '9'])
                    _key(d),
                  const SizedBox.shrink(),
                  _key('0'),
                  _KeyButton(
                    onTap: _onBackspace,
                    semanticLabel: 'حذف',
                    child: const Icon(Icons.backspace_outlined, size: 22),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _key(String d) => _KeyButton(
    onTap: () => _onDigit(d),
    semanticLabel: d,
    child: Text(
      d,
      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
    ),
  );
}

class _KeyButton extends StatelessWidget {
  const _KeyButton({
    required this.onTap,
    required this.child,
    required this.semanticLabel,
  });

  final VoidCallback onTap;
  final Widget child;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: AppColors.lightGray,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Center(child: ExcludeSemantics(child: child)),
        ),
      ),
    );
  }
}
