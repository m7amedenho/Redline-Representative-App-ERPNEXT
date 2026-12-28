import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/staff_orders.dart';

/// Who the order goes to: everybody the server allows, under their team, with
/// a tick for each, for a whole team and for all of them.
class PeoplePicker extends StatelessWidget {
  const PeoplePicker({
    super.key,
    required this.people,
    required this.chosen,
    required this.onChanged,
  });

  final List<Json> people;
  final Set<String> chosen;
  final ValueChanged<Set<String>> onChanged;

  void _set(Iterable<Json> rows, bool on) {
    final users = rows.map((p) => '${p['user']}');
    onChanged(on ? {...chosen, ...users} : chosen.difference(users.toSet()));
  }

  /// Ticked, empty, or a dash when only some of [rows] are chosen.
  bool? _state(List<Json> rows) {
    final count = rows.where((p) => chosen.contains(p['user'])).length;
    return count == 0
        ? false
        : count == rows.length
        ? true
        : null;
  }

  Widget _group(String label, List<Json> rows) => CheckboxListTile(
    dense: true,
    tristate: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    activeColor: AppColors.accent,
    value: _state(rows),
    onChanged: (_) => _set(rows, _state(rows) != true),
    title: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
  );

  @override
  Widget build(BuildContext context) {
    final teams = <String, List<Json>>{};
    for (final p in people) {
      teams.putIfAbsent('${p['team'] ?? ''}', () => []).add(p);
    }
    return Column(
      children: [
        _group('الكل (${people.length})', people),
        for (final team in teams.entries) ...[
          const Divider(height: 1),
          if (teams.length > 1) _group(team.key, team.value),
          for (final p in team.value)
            CheckboxListTile(
              dense: true,
              contentPadding: const EdgeInsetsDirectional.only(start: 20),
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: AppColors.accent,
              value: chosen.contains(p['user']),
              onChanged: (on) => _set([p], on == true),
              title: Text('${p['label']}'),
              subtitle: Text('${p['job'] ?? ''}'),
            ),
        ],
      ],
    );
  }
}
