import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'home_icon.dart';

/// One place of the bar.
typedef HomeTab = ({
  IconData icon,
  String label,
  VoidCallback onTap,
  int count,

  /// What [count] counts, read aloud.
  String counted,
});

/// The bar under the home screen: two places on each side of a raised button
/// that starts anything new. The first place is the home screen itself.
class HomeNavigation extends StatelessWidget {
  const HomeNavigation({super.key, required this.tabs, required this.onAdd})
    : assert(tabs.length == 4);

  final List<HomeTab> tabs;
  final VoidCallback onAdd;

  /// How far the button stands out of the bar.
  static const _out = 12.0;

  @override
  Widget build(BuildContext context) {
    final ink = AppColors.accentInk;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: _out),
            child: Material(
              color: AppColors.white,
              elevation: 16,
              shadowColor: const Color(0x55000000),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(26),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 70,
                  child: Row(
                    children: [
                      for (final (i, tab) in tabs.indexed) ...[
                        // Under the button.
                        if (i == 2) const SizedBox(width: 64),
                        Expanded(child: _tab(tab, ink, selected: i == 0)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'عملية جديدة',
            excludeSemantics: true,
            onTap: onAdd,
            child: Material(
              color: AppColors.accent,
              elevation: 6,
              shadowColor: AppColors.accent,
              shape: const CircleBorder(
                side: BorderSide(color: AppColors.white, width: 3),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onAdd,
                child: SizedBox.square(
                  dimension: 52,
                  child: Icon(
                    Icons.add_rounded,
                    size: 28,
                    color: AppColors.on(AppColors.accent),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tab(HomeTab tab, Color ink, {required bool selected}) {
    final color = selected ? ink : AppColors.midGray;
    return Semantics(
      button: true,
      selected: selected,
      label: tab.count > 0
          ? '${tab.label}، ${tab.count} ${tab.counted}'
          : tab.label,
      excludeSemantics: true,
      onTap: tab.onTap,
      child: InkWell(
        onTap: tab.onTap,
        customBorder: const StadiumBorder(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 54,
              height: 32,
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: selected ? ink.withValues(alpha: 0.11) : null,
                shape: const StadiumBorder(),
              ),
              child: Badge(
                isLabelVisible: tab.count > 0,
                backgroundColor: AppColors.danger,
                textColor: AppColors.white,
                label: Text(tab.count > 99 ? '99+' : '${tab.count}'),
                child: Icon(tab.icon, color: color, size: 24),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tab.label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  height: 1.3,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What can be started from the button of the bar: (drawing, label, route).
const _new = [
  ('invoice', 'فاتورة بيع', '/sales-invoice'),
  ('order', 'طلبية مبيعات', '/sales-order'),
  ('collect', 'تحصيل', '/payment-entry'),
  ('visit', 'زيارة', '/customer-visits'),
  ('expense', 'مصروف', '/expenses'),
  ('new-customer', 'عميل جديد', '/customer-registration'),
];

/// The route picked, or null.
Future<String?> pickNewWork(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.white,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final tile = Color.lerp(AppColors.white, AppColors.accentInk, 0.09)!;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'عملية جديدة',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                for (var row = 0; row < _new.length; row += 3)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, (icon, label, route))
                          in _new.skip(row).take(3).indexed)
                        Expanded(
                          child: Semantics(
                            button: true,
                            label: label,
                            excludeSemantics: true,
                            onTap: () => Navigator.of(context).pop(route),
                            child: InkWell(
                              onTap: () => Navigator.of(context).pop(route),
                              borderRadius: BorderRadius.circular(20),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 10,
                                ),
                                child: Column(
                                  children: [
                                    Container(
                                      width: 68,
                                      height: 68,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: tile,
                                        borderRadius: BorderRadius.circular(22),
                                      ),
                                      child: HomeIcon(
                                        icon,
                                        size: 54,
                                        behind: tile,
                                        turn: row + i,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      label,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
