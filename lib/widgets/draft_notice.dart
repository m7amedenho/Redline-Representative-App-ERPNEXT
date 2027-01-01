import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';
import '../utils/activity_report.dart';
import '../utils/due_reminders.dart';
import '../utils/form_draft.dart';

String _since(DateTime at) {
  final time = clockLabel(at.hour, at.minute);
  return DateUtils.isSameDay(at, DateTime.now())
      ? time
      : '${dayOf(at.toIso8601String())}  $time';
}

/// Above a form that was filled again from what was kept.
class RestoredNotice extends StatelessWidget {
  const RestoredNotice({required this.at, required this.onRestart, super.key});

  final DateTime at;
  final VoidCallback onRestart;

  Future<void> _ask(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('البدء من جديد؟'),
        content: const Text('سيُحذف ما كُتب في هذه الشاشة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'البدء من جديد',
              style: TextStyle(color: AppColors.danger),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
    if (sure == true) onRestart();
  }

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Row(
      children: [
        const Icon(Icons.history_rounded, color: AppColors.success, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'تابع من حيث توقفت (${_since(at)})',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
        TextButton(
          onPressed: () => _ask(context),
          child: const Text('بدء جديد'),
        ),
      ],
    ),
  );
}

/// On the home screen: the forms left unfinished, each opening where it was.
class DraftCards extends StatefulWidget {
  const DraftCards({super.key});

  @override
  State<DraftCards> createState() => _DraftCardsState();
}

class _DraftCardsState extends State<DraftCards> {
  static const _forms = [
    ('sales-invoice', 'فاتورة لم تكتمل'),
    ('sales-order', 'طلبية لم تكتمل'),
  ];

  List<({String route, String title, String detail})> _drafts = const [];

  @override
  void initState() {
    super.initState();
    FormDraft.changed.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    FormDraft.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final drafts = <({String route, String title, String detail})>[];
    for (final (form, title) in _forms) {
      final kept = await FormDraft.peek(form);
      if (kept == null) continue;
      drafts.add((
        route: '/$form',
        title: title,
        detail: [
          ?pickedFromJson(kept.data['customer'])?.label,
          _since(kept.at),
        ].join('  •  '),
      ));
    }
    if (mounted) setState(() => _drafts = drafts);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final draft in _drafts)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Material(
            color: AppColors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              side: const BorderSide(color: Color(0xFFEAEAEA)),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: () => context.push(draft.route),
              leading: const Icon(
                Icons.edit_note_rounded,
                color: AppColors.black,
              ),
              title: Text(
                draft.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(draft.detail),
              trailing: const Text(
                'متابعة',
                style: TextStyle(
                  color: AppColors.success,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
