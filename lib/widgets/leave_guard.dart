import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';

/// Asks before Back throws away what was typed into a form. Nothing is asked
/// when there is nothing to lose. [onBack] stands in for leaving, where Back
/// only goes to the form's previous step.
class LeaveGuard extends StatelessWidget {
  const LeaveGuard({
    required this.hasUnsaved,
    required this.child,
    this.onBack,
    this.onDiscard,
    super.key,
  });

  final bool Function() hasUnsaved;
  final VoidCallback? onBack;

  /// Set by a form that is kept on the phone: leaving may then leave it for
  /// later, and this is called when it is given up instead.
  final Future<void> Function()? onDiscard;
  final Widget child;

  Future<void> _leave(BuildContext context) async {
    if (onBack != null) return onBack!();
    if (hasUnsaved()) {
      final kept = onDiscard != null;
      // true: leave and keep nothing; false: leave it for later.
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(kept ? 'لم يكتمل الإدخال' : 'الخروج دون حفظ؟'),
          content: Text(
            kept
                ? 'يمكنك إكماله لاحقًا من حيث توقفت، أو حذفه.'
                : 'سيُحذف ما أدخلته في هذه الشاشة.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                kept ? 'حذف' : 'خروج دون حفظ',
                style: const TextStyle(color: AppColors.danger),
              ),
            ),
            if (kept)
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('إكمال لاحقًا'),
              ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(
                'متابعة الإدخال',
                style: TextStyle(
                  color: AppColors.black,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
      if (discard == null) return;
      if (discard) await onDiscard?.call();
      if (!context.mounted) return;
    }
    final navigator = Navigator.of(context);
    navigator.canPop() ? navigator.pop() : context.go('/home');
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leave(context);
    },
    child: child,
  );
}
