import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/activity_report.dart';

/// [chosen] after [type] was tapped. Somebody new was only visited to win
/// him, so that one stands alone: it clears the others, and they clear it.
Set<String> toggleVisitType(Set<String> chosen, String type) {
  if (chosen.contains(type)) return {...chosen}..remove(type);
  if (type == newCustomerVisit) return {type};
  return {...chosen, type}..remove(newCustomerVisit);
}

/// The server keeps one visit for a customer in a day: more go into it.
String visitSaved(Map<String, dynamic> created) => created['joined'] == 1
    ? 'أُضيفت إلى زيارة اليوم لهذا العميل بوقتها وملاحظاتها'
    : 'تم تسجيل الزيارة بنجاح';

/// What a visit was for: one thing or more.
class VisitTypeChips extends StatelessWidget {
  const VisitTypeChips({
    super.key,
    required this.types,
    required this.chosen,
    required this.onChanged,
  });

  final List<String> types;
  final Set<String> chosen;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final type in types)
        FilterChip(
          label: Text(type),
          selected: chosen.contains(type),
          selectedColor: AppColors.accent,
          checkmarkColor: AppColors.white,
          labelStyle: TextStyle(
            color: chosen.contains(type) ? AppColors.white : AppColors.black,
            fontWeight: FontWeight.w700,
          ),
          onSelected: (_) => onChanged(toggleVisitType(chosen, type)),
        ),
    ],
  );
}
