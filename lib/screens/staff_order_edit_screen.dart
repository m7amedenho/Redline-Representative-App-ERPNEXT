import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/staff_orders.dart';
import '../widgets/people_picker.dart';

const _weekdays = {
  'sat': 'السبت',
  'sun': 'الأحد',
  'mon': 'الاثنين',
  'tue': 'الثلاثاء',
  'wed': 'الأربعاء',
  'thu': 'الخميس',
  'fri': 'الجمعة',
};

String clockLabel(String time) {
  final parts = time.split(':').map(int.parse).toList();
  final hour = (parts[0] - 1) % 12 + 1;
  return '$hour:${parts[1].toString().padLeft(2, '0')} ${parts[0] < 12 ? 'ص' : 'م'}';
}

/// Writes a new order, or changes [order], one the user gave before.
class StaffOrderEditScreen extends StatefulWidget {
  const StaffOrderEditScreen({
    super.key,
    this.order,
    this.loadPeople = StaffOrders.people,
    this.save = StaffOrders.save,
  });

  final Json? order;
  final Future<List<Json>> Function() loadPeople;
  final Future<Json> Function(Json) save;

  @override
  State<StaffOrderEditScreen> createState() => _StaffOrderEditScreenState();
}

class _StaffOrderEditScreenState extends State<StaffOrderEditScreen> {
  late final _title = TextEditingController(text: widget.order?['title']);
  late final _message = TextEditingController(text: widget.order?['message']);
  late bool _repeat = widget.order?['repeat'] == 1;
  late int _every = (widget.order?['every_days'] as num?)?.toInt() ?? 1;
  late final Set<String> _days = {
    ...((widget.order?['weekdays'] as List?) ?? const []).cast<String>(),
  };
  late final Set<String> _times = {
    ...((widget.order?['times'] as List?) ?? const []).cast<String>(),
  };
  late String? _until = widget.order?['until_date'] as String?;
  late Set<String> _chosen = {
    for (final p in (widget.order?['people'] as List?) ?? const [])
      '${(p as Map)['user']}',
  };

  /// The same for every try, so a lost answer never makes a second order.
  final _requestKey = ErpService.newRequestKey();
  List<Json>? _people;
  String? _peopleError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _peopleError = null);
    try {
      final people = await widget.loadPeople();
      // Those already on the order stay visible even if no longer offered.
      final offered = {for (final p in people) p['user']};
      for (final p in (widget.order?['people'] as List?) ?? const []) {
        if (!offered.contains((p as Map)['user'])) {
          people.add({
            'user': p['user'],
            'label': p['label'],
            'team': 'المكتب',
          });
        }
      }
      if (mounted) setState(() => _people = people);
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _peopleError = message);
    }
  }

  Future<void> _addTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
      helpText: 'وقت الإرسال',
    );
    if (picked == null || !mounted) return;
    setState(
      () => _times.add(
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}',
      ),
    );
  }

  Future<void> _pickUntil() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final saved = DateTime.tryParse(_until ?? '');
    final picked = await showDatePicker(
      context: context,
      firstDate: today,
      lastDate: today.add(const Duration(days: 730)),
      initialDate: saved != null && !saved.isBefore(today) ? saved : today,
    );
    if (picked == null || !mounted) return;
    setState(() => _until = picked.toIso8601String().substring(0, 10));
  }

  String? _problem() {
    if (_title.text.trim().isEmpty) {
      return 'يرجى كتابة عنوان الأمر';
    }
    if (_message.text.trim().isEmpty) return 'يرجى كتابة نص الأمر';
    if (_chosen.isEmpty) return 'يرجى تحديد مستلمي الأمر';
    if (_repeat && _times.isEmpty) {
      return 'يجب تحديد وقت واحد على الأقل للتكرار';
    }
    return null;
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) return _say(problem);
    setState(() => _saving = true);
    try {
      await widget.save({
        'name': ?widget.order?['name'],
        'request_key': _requestKey,
        'title': _title.text.trim(),
        'message': _message.text.trim(),
        'users': _chosen.toList(),
        'repeat': _repeat ? 1 : 0,
        'every_days': _every,
        'weekdays': _days.toList(),
        'times': _times.toList()..sort(),
        'until_date': _until,
      });
      if (!mounted) return;
      _say(widget.order == null ? 'تم إرسال الأمر' : 'تم حفظ التعديل');
      context.pop();
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message != null) _say(message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _card(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    // ListTiles paint on the nearest Material, which must be above the colour.
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final people = _people;
    final times = _times.toList()..sort();
    final editing = widget.order != null;
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: Text(editing ? 'تعديل الأمر' : 'أمر جديد')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              _card('الأمر', [
                TextField(
                  controller: _title,
                  maxLength: 140,
                  decoration: const InputDecoration(
                    labelText: 'العنوان',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _message,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(labelText: 'نص الأمر'),
                ),
              ]),
              _card('المستلمون (${_chosen.length})', [
                if (_peopleError != null) ...[
                  Text(
                    _peopleError!,
                    style: const TextStyle(color: AppColors.danger),
                  ),
                  TextButton(
                    onPressed: _load,
                    child: const Text('حاول مرة أخرى'),
                  ),
                ] else if (people == null)
                  const Center(child: CircularProgressIndicator())
                else if (people.isEmpty)
                  const Text('لا يوجد مستخدمون يمكنك الإرسال إليهم حاليًا')
                else
                  PeoplePicker(
                    people: people,
                    chosen: _chosen,
                    onChanged: (v) => setState(() => _chosen = v),
                  ),
              ]),
              _card('التكرار', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: AppColors.accent,
                  value: _repeat,
                  onChanged: (v) => setState(() => _repeat = v),
                  title: const Text('أمر متكرر'),
                  subtitle: Text(
                    editing
                        ? 'عند تغيير العنوان أو النص يُعاد إرسال الأمر إلى الجميع'
                        : 'يُرسَل الأمر فور الحفظ في جميع الأحوال',
                  ),
                ),
                if (_repeat) ...[
                  const SizedBox(height: 8),
                  const Text('أوقات الإرسال اليومية'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final time in times)
                        InputChip(
                          label: Text(clockLabel(time)),
                          onDeleted: () => setState(() => _times.remove(time)),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('إضافة وقت'),
                        onPressed: _addTime,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _every == 1 ? 'كل يوم' : 'مرة كل $_every يوم',
                        ),
                      ),
                      IconButton(
                        tooltip: 'أقل',
                        onPressed: _every > 1
                            ? () => setState(() => _every--)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                      ),
                      IconButton(
                        tooltip: 'أكثر',
                        onPressed: () => setState(() => _every++),
                        icon: const Icon(Icons.add_circle_outline_rounded),
                      ),
                    ],
                  ),
                  const Text('أيام محددة (اتركها دون تحديد لأي يوم)'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final day in _weekdays.entries)
                        FilterChip(
                          label: Text(day.value),
                          selected: _days.contains(day.key),
                          onSelected: (on) => setState(
                            () =>
                                on ? _days.add(day.key) : _days.remove(day.key),
                          ),
                        ),
                    ],
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.event_rounded),
                    title: Text(
                      _until == null ? 'مستمر حتى إيقافه' : 'حتى $_until',
                    ),
                    onTap: _pickUntil,
                    trailing: _until == null
                        ? null
                        : IconButton(
                            tooltip: 'بدون تاريخ نهاية',
                            onPressed: () => setState(() => _until = null),
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ],
              ]),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(
                  _saving
                      ? 'جارٍ الحفظ...'
                      : editing
                      ? 'حفظ التعديل'
                      : 'إرسال الأمر (${_chosen.length})',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
