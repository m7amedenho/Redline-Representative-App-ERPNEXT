import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// What can be done with a document, side by side: moving it on comes first
/// and is the only full one, then asking for a change, then refusing it.
class ActionTiles extends StatelessWidget {
  const ActionTiles({required this.actions, required this.onAction, super.key});

  final List<String> actions;

  /// Null while one of them is under way.
  final void Function(String action)? onAction;

  static int _rank(String action) => action.contains('رفض')
      ? 2
      : action.contains('تعديل')
      ? 1
      : 0;

  @override
  Widget build(BuildContext context) {
    // A user of two roles is offered the same action twice.
    final all = actions.toSet().toList()
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    if (all.length == 1 && _rank(all.single) == 0) {
      return FilledButton(
        onPressed: onAction == null ? null : () => onAction!(all.single),
        child: Text(all.single),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < all.length; i += 3)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (j, action) in all.skip(i).take(3).indexed) ...[
                    if (j > 0) const SizedBox(width: 10),
                    Expanded(child: _tile(action)),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _tile(String action) {
    final rank = _rank(action);
    final (color, icon) = switch (rank) {
      2 => (AppColors.danger, Icons.close_rounded),
      1 => (AppColors.warning, Icons.edit_rounded),
      _ when action.contains('إرسال') => (AppColors.accent, Icons.send_rounded),
      _ => (AppColors.accent, Icons.check_rounded),
    };
    final full = rank == 0;
    final ink = full ? AppColors.on(color) : color;
    final shape = BorderRadius.circular(AppRadius.card);
    return Opacity(
      opacity: onAction == null ? 0.5 : 1,
      child: Semantics(
        button: true,
        enabled: onAction != null,
        child: Material(
          color: full ? color : Color.lerp(AppColors.white, color, 0.07),
          shape: RoundedRectangleBorder(
            borderRadius: shape,
            side: full
                ? BorderSide.none
                : BorderSide(color: color.withValues(alpha: 0.45)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onAction == null ? null : () => onAction!(action),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: full ? 0.2 : 0.13),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: ink, size: 24),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    action,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: ink,
                      fontSize: 13.5,
                      height: 1.35,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
