import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/erp_error_handling.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../theme/app_theme.dart';
import '../widgets/row_sync_icon.dart';
import 'document_detail_screen.dart';

class _DoctypeConfig {
  const _DoctypeConfig(this.label, this.subtitleFields, this.amountField);

  final String label;

  /// Tried in order — first non-empty one wins. Only doctypes this app
  /// already relies on elsewhere (Sales Order/Invoice, Payment Entry) get
  /// real field names here; the rest stay empty rather than guess an
  /// unconfirmed field name that could make the whole query error out.
  final List<String> subtitleFields;
  final String? amountField;
}

const _doctypeConfigs = <String, _DoctypeConfig>{
  'Customer': _DoctypeConfig('عميل', ['customer_name'], null),
  'Sales Order': _DoctypeConfig('طلبية مبيعات', [
    'customer_name',
    'customer',
  ], 'grand_total'),
  'Sales Invoice': _DoctypeConfig('فاتورة مبيعات', [
    'customer_name',
    'customer',
  ], 'grand_total'),
  'Payment Entry': _DoctypeConfig('تحصيل', [
    'party_name',
    'party',
  ], 'paid_amount'),
  'Material Request': _DoctypeConfig('طلب مواد', [], null),
  'Stock Entry': _DoctypeConfig('حركة مخزون', [], null),
  'Expense Claim': _DoctypeConfig('مصروف', [], null),
  'Vehicle Log': _DoctypeConfig('صيانة/وقود سيارة', [], null),
};

/// Generic "pending my approval" browser: pick a DocType → pick one of its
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
          _error =
              'لا توجد دورة اعتماد نشطة لهذا النوع من المستندات على الخادم';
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
      setState(() => _error = 'تعذر جلب المستندات: ${errorText(e)}');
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
        content: Text('تم: $succeeded — تجاهل: $skipped — فشل: $failed'),
      ),
    );
    final state = _selectedState;
    if (state != null) await _pickState(state);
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
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            children: [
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
                      color: selected ? AppColors.white : AppColors.black,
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
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
                        color: selected ? AppColors.white : AppColors.black,
                        fontWeight: FontWeight.w700,
                      ),
                      backgroundColor: AppColors.white,
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 24),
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
                                  ? 'جاري التنفيذ...'
                                  : 'إجراء على المحدد (${_selectedNames.length})',
                            ),
                          ),
                      ],
                    ),
                  ),
                ..._results.map((doc) {
                  final doctype = _doctype!;
                  final config = _doctypeConfigs[doctype]!;
                  final name = doc['name'] as String;
                  String subtitle = doctype;
                  for (final field in config.subtitleFields) {
                    final value = doc[field] as String?;
                    if (value != null && value.isNotEmpty) {
                      subtitle = value;
                      break;
                    }
                  }
                  final amount = config.amountField != null
                      ? doc[config.amountField]
                      : null;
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
                        onTap: () =>
                            context.push(documentDetailRoute(doctype, name)),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Checkbox(
                                value: selected,
                                activeColor: AppColors.accent,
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
                                      name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppColors.midGray,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (amount != null)
                                Text(
                                  '$amount',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              const SizedBox(width: 6),
                              RowSyncIcon(fromCache: _fromCache),
                              const Icon(
                                Icons.chevron_left_rounded,
                                color: AppColors.midGray,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
