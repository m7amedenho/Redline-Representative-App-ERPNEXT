import 'package:flutter/material.dart';

import '../services/calendar_service.dart';
import '../theme/app_theme.dart';
import '../utils/due_reminders.dart';

/// Lets the user choose how due invoices are reminded of: in the calendar by
/// themselves or not, how long before, and at what time. Returns the choice
/// once it is in force, null when left as it was.
Future<DueReminders?> showReminderSheet(BuildContext context) async {
  final current = await CalendarService.reminders();
  if (!context.mounted) return null;
  return showModalBottomSheet<DueReminders>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
    ),
    builder: (_) => ReminderSheet(current: current),
  );
}

class ReminderSheet extends StatefulWidget {
  const ReminderSheet({
    required this.current,
    this.save = CalendarService.saveReminders,
    super.key,
  });

  final DueReminders current;
  final Future<int?> Function(DueReminders chosen) save;

  @override
  State<ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<ReminderSheet> {
  late DueReminders _chosen = widget.current;
  bool _saving = false;
  String? _error;

  void _toggle(int day) {
    final days = _chosen.days.toList();
    days.contains(day) ? days.remove(day) : days.add(day);
    days.sort((a, b) => b - a);
    setState(() => _chosen = _chosen.copyWith(days: days));
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _chosen.hour, minute: _chosen.minute),
      helpText: 'وقت التنبيه',
      confirmText: 'اختيار',
      cancelText: 'إلغاء',
    );
    if (time == null || !mounted) return;
    setState(
      () => _chosen = _chosen.copyWith(hour: time.hour, minute: time.minute),
    );
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final count = await widget.save(_chosen);
    if (!mounted) return;
    if (count == null) {
      setState(() {
        _saving = false;
        _error = CalendarService.lastError ?? 'تعذر تحديث مواعيد التقويم.';
      });
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop(_chosen);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          _chosen.auto
              ? 'تم الحفظ. عدد مواعيد الاستحقاق في التقويم: $count'
              : 'تم الحفظ. لن تُضاف الفواتير إلى التقويم تلقائيًا.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const heading = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);
    return PopScope(
      // The calendar is being written.
      canPop: !_saving,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'تنبيهات الاستحقاق',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              const Text(
                'تصلك التنبيهات من تقويم الهاتف، حتى لو كان التطبيق مغلقًا.',
                style: TextStyle(color: AppColors.midGray, fontSize: 13),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _chosen.auto,
                activeThumbColor: AppColors.accent,
                onChanged: _saving
                    ? null
                    : (on) =>
                          setState(() => _chosen = _chosen.copyWith(auto: on)),
                title: const Text('التنبيه بجميع الفواتير', style: heading),
                subtitle: const Text(
                  'تُضاف الفواتير المستحقة تلقائيًا، وتُحذف بعد سدادها',
                  style: TextStyle(color: AppColors.midGray, fontSize: 12),
                ),
              ),
              const Divider(height: 24),
              const Text('موعد التنبيه', style: heading),
              const SizedBox(height: 2),
              const Text(
                'يمكنك اختيار أكثر من موعد',
                style: TextStyle(color: AppColors.midGray, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final day in {
                    ...DueReminders.choices,
                    ...widget.current.days,
                  })
                    FilterChip(
                      label: Text(DueReminders.dayLabel(day)),
                      selected: _chosen.days.contains(day),
                      onSelected: _saving ? null : (_) => _toggle(day),
                      showCheckmark: false,
                      backgroundColor: AppColors.lightGray,
                      selectedColor: AppColors.accent,
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _chosen.days.contains(day)
                            ? AppColors.on(AppColors.accent)
                            : AppColors.black,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Material(
                color: AppColors.lightGray,
                borderRadius: BorderRadius.circular(AppRadius.field),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('وقت التنبيه', style: heading),
                  subtitle: const Text(
                    'اضغط لتغييره',
                    style: TextStyle(color: AppColors.midGray, fontSize: 12),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.deep,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _chosen.timeLabel,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.white,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.edit_rounded,
                          size: 16,
                          color: AppColors.white,
                        ),
                      ],
                    ),
                  ),
                  onTap: _saving ? null : _pickTime,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: _saving || _chosen.days.isEmpty ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: AppColors.white,
                        ),
                      )
                    : Text(
                        _chosen.days.isEmpty
                            ? 'اختر موعدًا واحدًا على الأقل'
                            : 'حفظ',
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
