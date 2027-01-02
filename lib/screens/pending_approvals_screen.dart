import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/erp_error_handling.dart';
import '../services/cache_service.dart';
import '../services/auth_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../utils/money.dart';
import '../widgets/form_parts.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/row_sync_icon.dart';
import 'document_detail_screen.dart';

class _DoctypeConfig {
  const _DoctypeConfig(
    this.label,
    this.subtitleFields,
    this.amountField, [
    this.dueField,
  ]);

  final String label;

  /// Tried in order — first non-empty one wins. Only doctypes this app
  /// already relies on elsewhere (Sales Order/Invoice, Payment Entry) get
  /// real field names here; the rest stay empty rather than guess an
  /// unconfirmed field name that could make the whole query error out.
  final List<String> subtitleFields;
  final String? amountField;

  /// When its money is due.
  final String? dueField;
}

const _doctypeConfigs = <String, _DoctypeConfig>{
  'Customer': _DoctypeConfig('عميل', ['customer_name'], null),
  'Sales Order': _DoctypeConfig('طلبية مبيعات', [
    'customer_name',
    'customer',
  ], 'grand_total'),
  'Sales Invoice': _DoctypeConfig(
    'فاتورة مبيعات',
    ['customer_name', 'customer'],
    'grand_total',
    'due_date',
  ),
  'Payment Entry': _DoctypeConfig('تحصيل', [
    'party_name',
    'party',
  ], 'paid_amount'),
  'Material Request': _DoctypeConfig('طلب مواد', [], null),
  'Stock Entry': _DoctypeConfig('حركة مخزون', [], null),
  'Expense Claim': _DoctypeConfig('مصروف', [], null),
  'Vehicle Log': _DoctypeConfig('صيانة/وقود سيارة', [], null),
};

/// The states of [workflow] in which a document waits for somebody with
/// [roles]: those the user can move on from, leaving out the first one (not
/// sent yet), and a state from which the user can only send it back.
List<String> statesWaitingFor(
  Map<String, dynamic> workflow,
  List<String> roles,
) {
  List<Map> rows(String field) => switch (workflow[field]) {
    final List list => list.whereType<Map>().toList(),
    _ => const [],
  };
  final order = [for (final s in rows('states')) '${s['state']}'];
  return [
    for (final (index, state) in order.indexed)
      if (index > 0 &&
          rows('transitions').any(
            (t) =>
                t['state'] == state &&
                roles.contains(t['allowed']) &&
                order.indexOf('${t['next_state']}') > index,
          ))
        state,
  ];
}

/// The workflow of [doctype] in use; null without one.
Future<Map<String, dynamic>?> _workflowOf(String doctype) async =>
    (await CacheService.getListCached(
      cacheDoctype: 'Workflow_active',
      cacheKey: doctype,
      fetch: () async {
        final active = await ErpService.getList(
          'Workflow',
          filters: [
            ['document_type', '=', doctype],
            ['is_active', '=', 1],
          ],
          fields: const ['name'],
          limit: 1,
        );
        if (active.isEmpty) return [];
        return [
          await ErpService.getDoc('Workflow', active.first['name'] as String),
        ];
      },
    )).rows.firstOrNull;

/// The documents of one kind that wait for somebody with [roles]; null when
/// none of that kind ever does.
Future<CachedListResult?> documentsWaiting(
  String doctype,
  List<String> roles,
) async {
  final workflow = await _workflowOf(doctype);
  if (workflow == null) return null;
  final states = statesWaitingFor(workflow, roles);
  if (states.isEmpty) return null;
  final config = _doctypeConfigs[doctype]!;
  return CacheService.getListCached(
    cacheDoctype: '${doctype}_pending_list',
    cacheKey: 'mine',
    fetch: () => ErpService.getList(
      doctype,
      filters: [
        ['workflow_state', 'in', states],
      ],
      fields: [
        'name',
        'workflow_state',
        'modified',
        ...config.subtitleFields,
        if (config.amountField != null) config.amountField!,
        ?config.dueField,
      ],
      orderBy: 'modified desc',
      limit: 50,
    ),
  );
}

/// How many documents wait for the user. Null when approving is no part of
/// their work, or when nothing could be known.
Future<int?> countWaitingForMe() async {
  final roles = await AuthService.currentUserRoles();
  if (roles.isEmpty) return null;
  final found = await Future.wait([
    for (final doctype in _doctypeConfigs.keys)
      documentsWaiting(
        doctype,
        roles,
      ).then<int?>((r) => r?.rows.length, onError: (_) => null),
  ]);
  final known = found.nonNulls;
  return known.isEmpty ? null : known.fold<int>(0, (sum, n) => sum + n);
}

/// Opens on what waits for the user, of every kind. Below it, every other
/// state can be looked up. The latter is a generic browser: pick a DocType → pick one of its
/// *real*, live-fetched workflow states (via `ErpService.getWorkflowDefinition`,
/// same call already used for the workflow stepper on
/// [DocumentDetailScreen]) → list documents currently in that state.
///
/// Deliberately doesn't hardcode any workflow state name or role (e.g.
/// "WF - Region Manager") — state names differ per site/DocType and aren't
/// known here. Whoever opens this screen only ever sees what the server's
/// own permissions actually return; a rep with no approval role just gets
/// empty lists, same fail-open behavior as everywhere else in this app.
class PendingApprovalsScreen extends StatefulWidget {
  const PendingApprovalsScreen({super.key});

  @override
  State<PendingApprovalsScreen> createState() => _PendingApprovalsScreenState();
}

class _PendingApprovalsScreenState extends State<PendingApprovalsScreen> {
  String? _doctype;
  List<String> _states = [];
  bool _loadingStates = false;

  String? _selectedState;
  List<Map<String, dynamic>> _results = [];
  bool _loadingResults = false;
  bool _fromCache = false;

  String? _error;

  final Set<String> _selectedNames = {};

  /// What waits for the user, by kind of document.
  Map<String, List<Map<String, dynamic>>> _waiting = {};
  bool _loadingWaiting = true;
  String? _waitingError;

  /// The list shown is one kind of [_waiting], not a state looked up.
  bool get _onWaiting => _selectedState == null && _states.isEmpty;

  @override
  void initState() {
    super.initState();
    _loadWaiting();
  }

  Future<void> _loadWaiting() async {
    setState(() {
      _loadingWaiting = true;
      _waitingError = null;
    });
    final roles = await AuthService.currentUserRoles();
    if (!mounted) return;
    if (roles.isEmpty) {
      setState(() {
        _loadingWaiting = false;
        _waitingError = 'تعذّر التحقق من صلاحياتك. يُرجى إعادة المحاولة.';
      });
      return;
    }
    Object? failure;
    final found = <String, List<Map<String, dynamic>>>{};
    await Future.wait([
      for (final doctype in _doctypeConfigs.keys)
        () async {
          try {
            final result = await documentsWaiting(doctype, roles);
            if (result == null) return;
            found[doctype] = result.rows;
            if (result.fromCache) _fromCache = true;
          } catch (e) {
            failure ??= e;
          }
        }(),
    ]);
    if (!mounted) return;
    setState(() {
      _loadingWaiting = false;
      // In the order of the kinds, whichever answered first.
      _waiting = {
        for (final doctype in _doctypeConfigs.keys)
          if (found[doctype]?.isNotEmpty ?? false) doctype: found[doctype]!,
      };
      // Part of the list must not look like all of it.
      if (failure != null) _waitingError = errorText(failure!);
      if (_onWaiting) {
        if (!_waiting.containsKey(_doctype)) _doctype = null;
        _results = _waiting[_doctype] ?? [];
        // What was marked stays marked while it still waits.
        _selectedNames.retainAll({for (final doc in _results) doc['name']});
      }
    });
  }

  /// What was decided on inside no longer waits on the way back.
  Future<void> _openDocument(String doctype, String name) async {
    await context.push(documentDetailRoute(doctype, name));
    if (!mounted) return;
    final state = _selectedState;
    if (state != null) await _pickState(state);
    if (mounted) await _loadWaiting();
  }

  /// Null shows every kind together.
  void _showWaiting(String? doctype) => setState(() {
    _doctype = doctype;
    _states = [];
    _selectedState = null;
    _error = null;
    _selectedNames.clear();
    _results = _waiting[doctype] ?? [];
  });
  bool _bulkApproving = false;

  Future<void> _pickDoctype(String doctype) async {
    setState(() {
      _doctype = doctype;
      _states = [];
      _selectedState = null;
      _results = [];
      _selectedNames.clear();
      _error = null;
      _loadingStates = true;
    });
    try {
      final workflow = await ErpService.getWorkflowDefinition(doctype);
      final states = workflow?['states'];
      final parsed = states is List
          ? states
                .whereType<Map>()
                .map((s) => s['state']?.toString())
                .whereType<String>()
                .toList()
          : <String>[];
      if (!mounted) return;
      setState(() {
        _states = parsed;
        if (parsed.isEmpty) {
          _error = 'لا توجد موافقات مطلوبة لهذا النوع من المستندات';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'تعذر جلب حالات الاعتماد: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _loadingStates = false);
    }
  }

  Future<void> _pickState(String state) async {
    final doctype = _doctype;
    if (doctype == null) return;

    setState(() {
      _selectedState = state;
      _results = [];
      _selectedNames.clear();
      _error = null;
      _loadingResults = true;
    });

    try {
      final config = _doctypeConfigs[doctype]!;
      final result = await CacheService.getListStaleWhileRevalidate(
        cacheDoctype: '${doctype}_pending_list',
        cacheKey: state,
        onCacheHit: (cached) {
          if (!mounted) return;
          setState(() {
            _results = cached.rows;
            _fromCache = true;
            _loadingResults = false;
          });
        },
        fetch: () => ErpService.getList(
          doctype,
          filters: [
            ['workflow_state', '=', state],
          ],
          fields: [
            'name',
            'workflow_state',
            'modified',
            ...config.subtitleFields,
            if (config.amountField != null) config.amountField!,
            ?config.dueField,
          ],
          orderBy: 'modified desc',
          limit: 50,
        ),
      );
      if (!mounted) return;
      setState(() {
        _results = result.rows;
        _fromCache = result.fromCache;
        if (result.rows.isEmpty) {
          _error = 'لا توجد مستندات بهذه الحالة حاليًا';
        }
      });
    } catch (e) {
      if (!mounted) return;
      if (_results.isNotEmpty) {
        setState(() => _loadingResults = false);
        return;
      }
      setState(() => _error = 'تعذّر تحميل المستندات: ${errorText(e)}');
    } finally {
      if (mounted) setState(() => _loadingResults = false);
    }
  }

  /// Asks the server which actions the user has on each selected document
  /// (`get_transitions`), lets them choose one by its own name, and applies
  /// it to the documents offering it. No action name is known to the app, so
  /// any action added to a workflow — approve, reject, … — shows up here.
  Future<void> _bulkAct() async {
    final doctype = _doctype;
    if (doctype == null || _selectedNames.isEmpty) return;

    setState(() => _bulkApproving = true);
    final byAction = <String, List<Map<String, dynamic>>>{};
    var failed = 0;
    for (final name in List<String>.from(_selectedNames)) {
      try {
        final doc = await ErpService.getDoc(doctype, name);
        final transitions = await ErpService.callMethodListPost(
          '/api/method/frappe.model.workflow.get_transitions',
          params: {'doc': jsonEncode(doc)},
        );
        final actions = transitions
            .whereType<Map>()
            .map((t) => t['action']?.toString())
            .whereType<String>()
            .toSet();
        for (final action in actions) {
          (byAction[action] ??= []).add(doc);
        }
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    if (byAction.isEmpty) {
      setState(() => _bulkApproving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failed > 0
                ? 'تعذر جلب الإجراءات المتاحة، حاول مرة أخرى.'
                : 'لا توجد إجراءات متاحة لك على المستندات المحددة.',
          ),
        ),
      );
      return;
    }

    final action = await _chooseAction(byAction);
    if (action == null) {
      if (mounted) setState(() => _bulkApproving = false);
      return;
    }

    final docs = byAction[action]!;
    final skipped = _selectedNames.length - docs.length - failed;
    var succeeded = 0;
    for (final doc in docs) {
      try {
        await ErpService.callMethodPost(
          '/api/method/frappe.model.workflow.apply_workflow',
          params: {'doc': jsonEncode(doc), 'action': action},
        );
        succeeded++;
      } catch (_) {
        failed++;
      }
    }

    if (!mounted) return;
    setState(() {
      _bulkApproving = false;
      _selectedNames.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم: $succeeded | تجاهل: $skipped | فشل: $failed'),
      ),
    );
    final state = _selectedState;
    if (state != null) await _pickState(state);
    await _loadWaiting();
  }

  /// The action to apply, after the user picks and confirms it.
  Future<String?> _chooseAction(
    Map<String, List<Map<String, dynamic>>> byAction,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.white,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text(
                'اختر الإجراء',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            for (final entry in byAction.entries)
              ListTile(
                title: Text(entry.key),
                trailing: Text('${entry.value.length} مستند'),
                onTap: () => Navigator.of(context).pop(entry.key),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        title: Text(action),
        content: Text(
          'هل أنت متأكد من تنفيذ "$action" على ${byAction[action]!.length} مستند؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'تأكيد',
              style: TextStyle(
                color: AppColors.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    return confirmed == true ? action : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.lightGray,
      appBar: AppBar(title: const Text('بانتظار موافقتي')),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.accent,
          onRefresh: () async {
            final state = _selectedState;
            if (state != null) await _pickState(state);
            await _loadWaiting();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: [
              _waitingChips(),
              const SizedBox(height: 16),
              if (_onWaiting && _loadingWaiting && _waiting.isEmpty)
                const LoadingIndicator()
              else if (_onWaiting && _waitingError != null) ...[
                _note(_waitingError!),
                TextButton(
                  onPressed: _loadWaiting,
                  child: const Text('إعادة المحاولة'),
                ),
              ] else if (_onWaiting && _waiting.isEmpty)
                _note('لا توجد مستندات بانتظار موافقتك.'),
              if (_onWaiting && _doctype == null)
                for (final entry in _waiting.entries)
                  for (final doc in entry.value) _docCard(entry.key, doc),
              if (_loadingResults)
                Center(
                  child: CircularProgressIndicator(color: AppColors.accent),
                )
              else if (_error != null)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Center(
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.midGray),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else ...[
                if (_results.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => setState(() {
                            if (_selectedNames.length == _results.length) {
                              _selectedNames.clear();
                            } else {
                              _selectedNames
                                ..clear()
                                ..addAll(
                                  _results.map((d) => d['name'] as String),
                                );
                            }
                          }),
                          icon: Icon(
                            _selectedNames.length == _results.length
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: 18,
                          ),
                          label: Text('تحديد الكل (${_results.length})'),
                        ),
                        const Spacer(),
                        if (_selectedNames.isNotEmpty)
                          FilledButton.icon(
                            onPressed: _bulkApproving ? null : _bulkAct,
                            icon: _bulkApproving
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.white,
                                    ),
                                  )
                                : const Icon(Icons.done_all_rounded, size: 16),
                            label: Text(
                              _bulkApproving
                                  ? 'جارٍ التنفيذ...'
                                  : 'إجراء على المحدد (${_selectedNames.length})',
                            ),
                          ),
                      ],
                    ),
                  ),
                for (final doc in _results) _docCard(_doctype!, doc),
              ],
              const SizedBox(height: 16),
              MoreFields(
                key: const ValueKey('more'),
                title: 'البحث في جميع المستندات حسب الحالة',
                children: [
                  const SizedBox(height: 8),
                  const Text(
                    'نوع المستند',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _doctypeConfigs.entries.map((entry) {
                      final selected = entry.key == _doctype;
                      return ChoiceChip(
                        label: Text(entry.value.label),
                        selected: selected,
                        onSelected: (_) => _pickDoctype(entry.key),
                        selectedColor: AppColors.accent,
                        labelStyle: TextStyle(
                          color: selected
                              ? AppColors.on(AppColors.accent)
                              : AppColors.black,
                          fontWeight: FontWeight.w700,
                        ),
                        backgroundColor: AppColors.white,
                      );
                    }).toList(),
                  ),
                  if (_loadingStates) ...[
                    const SizedBox(height: 20),
                    Center(
                      child: CircularProgressIndicator(color: AppColors.accent),
                    ),
                  ] else if (_states.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'الحالة',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _states.map((state) {
                        final selected = state == _selectedState;
                        return ChoiceChip(
                          label: Text(state),
                          selected: selected,
                          onSelected: (_) => _pickState(state),
                          selectedColor: AppColors.accent,
                          labelStyle: TextStyle(
                            color: selected
                                ? AppColors.on(AppColors.accent)
                                : AppColors.black,
                            fontWeight: FontWeight.w700,
                          ),
                          backgroundColor: AppColors.white,
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _note(String text) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
    ),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: AppColors.midGray),
    ),
  );

  Widget _waitingChips() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final doctype in [null, ..._waiting.keys])
        ChoiceChip(
          showCheckmark: false,
          label: Text(
            doctype == null
                ? 'بانتظار موافقتي (${_waiting.values.fold(0, (n, l) => n + l.length)})'
                : '${_doctypeConfigs[doctype]!.label} (${_waiting[doctype]!.length})',
          ),
          selected: _onWaiting && _doctype == doctype,
          onSelected: (_) => _showWaiting(doctype),
          selectedColor: AppColors.accent,
          labelStyle: TextStyle(
            color: _onWaiting && _doctype == doctype
                ? AppColors.on(AppColors.accent)
                : AppColors.black,
            fontWeight: FontWeight.w700,
          ),
          backgroundColor: AppColors.white,
        ),
    ],
  );

  Widget _docCard(String doctype, Map<String, dynamic> doc) {
    final config = _doctypeConfigs[doctype]!;
    final name = doc['name'] as String;
    String subtitle = config.label;
    for (final field in config.subtitleFields) {
      final value = doc[field] as String?;
      if (value != null && value.isNotEmpty) {
        subtitle = value;
        break;
      }
    }
    final amount = config.amountField != null ? doc[config.amountField] : null;
    final selected = _selectedNames.contains(name);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: () => _openDocument(doctype, name),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                // One action fits one kind of document only.
                if (_doctype != null)
                  Checkbox(
                    value: selected,
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _selectedNames.add(name);
                      } else {
                        _selectedNames.remove(name);
                      }
                    }),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (subtitle != config.label) config.label,
                          name,
                          ?doc['workflow_state'] as String?,
                        ].join(' | '),
                        style: const TextStyle(
                          color: AppColors.midGray,
                          fontSize: 12.5,
                        ),
                      ),
                      if (doc[config.dueField] case final String due)
                        Text(
                          'تاريخ الاستحقاق: $due',
                          style: const TextStyle(
                            color: AppColors.black,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                if (amount != null)
                  Text(
                    amount is num ? '${formatMoney(amount)} ج.م' : '$amount',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                const SizedBox(width: 6),
                RowSyncIcon(fromCache: _fromCache),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.midGray,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
