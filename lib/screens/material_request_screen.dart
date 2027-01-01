import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../widgets/refusal_card.dart';
import '../widgets/leave_guard.dart';
import '../widgets/attachment_field.dart';
import '../widgets/form_parts.dart';
import '../utils/attachment_draft.dart';
import '../utils/print_draft.dart';
import '../local_db/sync_job_type.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/sync_engine.dart';
import '../services/sync_status_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/editable_quantity.dart';
import '../widgets/row_sync_icon.dart';
import '../widgets/item_picker.dart';
import '../widgets/swipe_to_confirm_button.dart';
import 'document_detail_screen.dart';

class _RequestLine {
  _RequestLine({required this.itemCode, required this.itemName});
  final String itemCode;
  final String itemName;
  double qty = 1;
}

class MaterialRequestScreen extends StatefulWidget {
  const MaterialRequestScreen({super.key, this.initialTab = 0});

  /// 1 opens on the shipments waiting to be received.
  final int initialTab;

  @override
  State<MaterialRequestScreen> createState() => _MaterialRequestScreenState();
}

class _MaterialRequestScreenState extends State<MaterialRequestScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  final List<_RequestLine> _lines = [];
  DateTime _requiredByDate = DateTime.now();

  List<Map<String, dynamic>> _pendingTransfers = [];
  bool _loadingPending = false;
  bool _pendingFromCache = false;
  String? _pendingError;
  String? _receivingName;
  String? _justReceivedName;

  final Map<String, Map<String, double>> _transferQuantities = {};

  List<Map<String, dynamic>> _completedTransfers = [];
  bool _loadingCompleted = false;
  String? _completedError;

  bool _submitting = false;
  bool _lastSubmitWasQueued = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tabController =
        TabController(length: 3, vsync: this, initialIndex: widget.initialTab)
          ..addListener(() {
            if (!_tabController.indexIsChanging) setState(() => _error = null);
            if (_tabController.index == 1 &&
                !_tabController.indexIsChanging &&
                _pendingTransfers.isEmpty &&
                !_loadingPending) {
              _loadPendingTransfers();
            }
            if (_tabController.index == 2 &&
                !_tabController.indexIsChanging &&
                _completedTransfers.isEmpty &&
                !_loadingCompleted) {
              _loadCompletedTransfers();
            }
          });
    if (widget.initialTab == 1) _loadPendingTransfers();
  }

  Future<void> _loadPendingTransfers() async {
    setState(() {
      _loadingPending = true;
      _pendingError = null;
    });
    try {
      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson == null) {
        setState(() {
          _loadingPending = false;
          _pendingError = 'لا يوجد سجل مندوب مرتبط بحسابك';
        });
        return;
      }
      final result = await CacheService.getListStaleWhileRevalidate(
        cacheDoctype: 'Stock Entry_pending_transfers',
        cacheKey: salesPerson,
        onCacheHit: (cached) {
          if (!mounted) return;
          _updateTransfers(cached.rows, cached.fromCache);
        },
        fetch: () async {
          final list = await ErpService.callMethodList(
            '/api/method/red_app.api.get_pending_transfers',
            params: {'sales_person': salesPerson},
          );
          return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        },
      );
      if (!mounted) return;
      _updateTransfers(result.rows, result.fromCache);
    } catch (e) {
      if (!mounted) return;
      if (_pendingTransfers.isNotEmpty) {
        setState(() => _loadingPending = false);
        return;
      }
      final message = handleErpError(context, e);
      setState(() {
        _loadingPending = false;
        _pendingError = message ?? 'تعذر تحميل النقلات بانتظار الاستلام';
      });
    }
  }

  void _updateTransfers(List<Map<String, dynamic>> rows, bool fromCache) {
    setState(() {
      _pendingTransfers = rows;
      _pendingFromCache = fromCache;
      _loadingPending = false;

      for (final row in rows) {
        final name = row['name'] as String;
        if (!_transferQuantities.containsKey(name)) {
          final items = row['items'] as List? ?? [];
          final qtys = <String, double>{};
          for (final item in items) {
            if (item is Map) {
              final itemCode = item['item_code']?.toString() ?? '';
              final qty = (item['qty'] as num?)?.toDouble() ?? 0.0;
              if (itemCode.isNotEmpty) qtys[itemCode] = qty;
            }
          }
          _transferQuantities[name] = qtys;
        }
      }
    });
  }

  Future<void> _loadCompletedTransfers() async {
    setState(() {
      _loadingCompleted = true;
      _completedError = null;
    });
    try {
      final salesPerson = await ErpService.resolveCurrentSalesPerson();
      if (salesPerson == null) {
        setState(() {
          _loadingCompleted = false;
          _completedError = 'لا يوجد سجل مندوب مرتبط بحسابك';
        });
        return;
      }
      final result = await CacheService.getListStaleWhileRevalidate(
        cacheDoctype: 'Stock Entry_completed_transfers',
        cacheKey: salesPerson,
        onCacheHit: (cached) {
          if (!mounted) return;
          setState(() {
            _completedTransfers = cached.rows;
            _loadingCompleted = false;
          });
        },
        fetch: () async {
          final list = await ErpService.callMethodList(
            '/api/method/red_app.api.get_completed_transfers',
            params: {'sales_person': salesPerson},
          );
          return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        },
      );
      if (!mounted) return;
      setState(() {
        _completedTransfers = result.rows;
        _loadingCompleted = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_completedTransfers.isNotEmpty) {
        setState(() => _loadingCompleted = false);
        return;
      }
      final message = handleErpError(context, e);
      setState(() {
        _loadingCompleted = false;
        _completedError = message ?? 'تعذر تحميل الشحنات السابقة';
      });
    }
  }

  Future<bool> _receiveTransfer(String stockEntryName) async {
    setState(() => _receivingName = stockEntryName);

    try {
      final qtys = _transferQuantities[stockEntryName] ?? {};
      final itemsToSubmit = qtys.entries
          .where((e) => e.value > 0)
          .map((e) => {'item_code': e.key, 'qty': e.value})
          .toList();

      if (itemsToSubmit.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يمكن استلام كمية صفر لجميع الأصناف'),
          ),
        );
        setState(() => _receivingName = null);
        return false;
      }

      var queued = !SyncStatusService().isOnline;
      if (!queued) {
        try {
          await ErpService.confirmMaterialReceipt(
            stockEntryName: stockEntryName,
            items: itemsToSubmit,
          );
        } on ErpException catch (e) {
          if (!e.isConnectivityFailure) rethrow;
          queued = true;
        }
      }
      if (queued) {
        await SyncEngine().enqueue(
          type: SyncJobType.genericApiCall,
          payload: {
            'operation': 'receiveTransfer',
            'name': stockEntryName,
            'items': itemsToSubmit,
          },
        );
        final left = [
          for (final row in _pendingTransfers)
            if (row['name'] != stockEntryName) row,
        ];
        final person = await ErpService.resolveCurrentSalesPerson();
        if (person != null) {
          await CacheService.put('Stock Entry_pending_transfers', person, left);
        }
        await SwipeToConfirmButton.celebrate(queued: true);
        if (!mounted) return true;
        setState(() {
          _pendingTransfers = left;
          _receivingName = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يوجد اتصال - حُفظ الاستلام وسيُرسل تلقائيًا'),
          ),
        );
        return true;
      }

      await SwipeToConfirmButton.celebrate();
      if (!mounted) return false;

      setState(() {
        _justReceivedName = stockEntryName;
        _receivingName = null;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم تحديث حالة المخزون بنجاح',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: AppColors.success,
        ),
      );

      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return true;

      setState(() {
        final idx = _pendingTransfers.indexWhere(
          (r) => r['name'] == stockEntryName,
        );
        if (idx != -1) {
          final confirmed = _pendingTransfers[idx];
          _pendingTransfers.removeAt(idx);
          unawaited(_keepPending());
          _completedTransfers.insert(0, confirmed);
        }
        _justReceivedName = null;
      });

      return true;
    } catch (e) {
      if (!mounted) return false;
      final message = handleErpError(context, e);
      if (message != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), backgroundColor: AppColors.danger),
        );
      }
      setState(() => _receivingName = null);
      return false;
    }
  }

  /// The count on the home screen goes down at once.
  Future<void> _keepPending() async {
    final person = await ErpService.resolveCurrentSalesPerson();
    if (person == null) return;
    await CacheService.put(
      'Stock Entry_pending_transfers',
      person,
      _pendingTransfers,
    );
  }

  final _attachments = AttachmentDraft();

  @override
  void dispose() {
    _tabController.dispose();
    // Still being saved: the files are on their way to the queue.
    if (!_submitting) _attachments.dispose();
    super.dispose();
  }

  Future<void> _addItem() async {
    final picked = await showItemPicker(
      context,
      stock: carStock,
      taken: {for (final line in _lines) line.itemCode: line.qty},
      shortage: false,
    );
    if (picked.isEmpty || !mounted) return;
    setState(() {
      for (final item in picked) {
        final same = _lines.where((l) => l.itemCode == item.code).firstOrNull;
        if (same != null) {
          same.qty += item.quantity;
        } else {
          _lines.add(
            _RequestLine(itemCode: item.code, itemName: item.name)
              ..qty = item.quantity,
          );
        }
      }
    });
  }

  Future<void> _pickRequiredByDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _requiredByDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _requiredByDate = picked);
  }

  Map<String, dynamic> _printDraft() => printDraft(
    lines: _lines.map(
      (l) => (code: l.itemCode, name: l.itemName, qty: l.qty, price: null),
    ),
  );

  Future<bool> _submitRequest() async {
    if (_lines.isEmpty) return false;

    setState(() {
      _submitting = true;
      _error = null;
      _lastSubmitWasQueued = false;
    });

    final fields = {
      'material_request_type': 'Material Transfer',
      'schedule_date': _requiredByDate.toIso8601String().split('T').first,
      'items': _lines
          .map((l) => {'item_code': l.itemCode, 'qty': l.qty})
          .toList(),
    };

    try {
      if (!SyncStatusService().isOnline) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.materialRequestCreate,
            payload: {...fields, ErpService.localPrintKey: _printDraft()},
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        await SwipeToConfirmButton.celebrate();
        if (!mounted) return true;
        setState(() => _lines.clear());
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يوجد اتصال - تم الحفظ وسيُرسل تلقائيًا'),
          ),
        );
        return true;
      }
      final created = await ErpService.createDoc('Material Request', fields);
      await _attachments.attachTo(
        'Material Request',
        created['name'] as String?,
      );
      await SwipeToConfirmButton.celebrate();
      if (!mounted) return true;
      setState(() => _lines.clear());
      final createdName = created['name'] as String?;
      if (createdName != null) {
        context.push(documentDetailRoute('Material Request', createdName));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إنشاء طلب المواد بنجاح')),
        );
      }
      return true;
    } catch (e) {
      if (e is ErpException && e.isConnectivityFailure) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.materialRequestCreate,
            payload: {...fields, ErpService.localPrintKey: _printDraft()},
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        await SwipeToConfirmButton.celebrate();
        if (!mounted) return true;
        setState(() => _lines.clear());
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر الاتصال - تم الحفظ وسيُرسل تلقائيًا'),
          ),
        );
        return true;
      }
      if (!mounted) return false;
      final message = handleErpError(context, e);
      if (message != null) setState(() => _error = message);
      showServerRefusal(context, e);
      return false;
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LeaveGuard(
      hasUnsaved: () =>
          !_submitting && (_lines.isNotEmpty || _attachments.paths.isNotEmpty),
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(
          title: const Text('المخزون'),
          bottom: AppTabs(
            controller: _tabController,
            tabs: const [
              Tab(text: 'طلب مواد'),
              Tab(text: 'شحنات واردة'),
              Tab(text: 'شحنات سابقة'),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildRequestTab(),
              _buildPendingTransfersTab(),
              _buildCompletedTransfersTab(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRequestTab() {
    final canSubmit = _lines.isNotEmpty && !_submitting;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              FormStep(1, 'الأصناف المطلوبة', done: _lines.isNotEmpty),
              for (final (index, line) in _lines.indexed)
                ItemLineCard(
                  name: line.itemName,
                  quantity: line.qty,
                  priced: false,
                  onQuantity: (qty) => setState(() => line.qty = qty),
                  onRemove: () => setState(() => _lines.removeAt(index)),
                ),
              AddButton(
                label: _lines.isEmpty ? 'إضافة صنف' : 'إضافة صنف آخر',
                onPressed: _addItem,
              ),
              const SizedBox(height: 24),
              const FormStep(2, 'تاريخ الاحتياج', done: true),
              PickerField(
                icon: Icons.event_rounded,
                hint: 'اختر التاريخ',
                value: _requiredByDate.toIso8601String().split('T').first,
                onTap: _pickRequiredByDate,
              ),
              AttachmentField(draft: _attachments),
              if (_error != null) ...[const SizedBox(height: 12), _errorRow()],
            ],
          ),
        ),
        SubmitBar(
          enabled: canSubmit,
          missing: [if (_lines.isEmpty) 'الأصناف'],
          child: SwipeToConfirmButton(
            label: 'اسحب لإرسال طلب المواد',
            autoResetAfter: const Duration(seconds: 2),
            confirmedLabel: 'تم إرسال الطلب',
            onConfirmed: _submitRequest,
            wasQueued: () => _lastSubmitWasQueued,
          ),
        ),
      ],
    );
  }

  Widget _buildPendingTransfersTab() {
    if (_loadingPending) return const LoadingIndicator();
    if (_pendingError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _pendingError!,
            style: const TextStyle(color: AppColors.danger),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _loadPendingTransfers,
      child: _pendingTransfers.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(20),
              children: [_emptyCard('لا توجد نقلات بانتظار استلامك حاليًا')],
            )
          : ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: _pendingTransfers.length,
              itemBuilder: (context, index) {
                final row = _pendingTransfers[index];
                final name = row['name'] as String;
                final receiving = _receivingName == name;
                final justReceived = _justReceivedName == name;
                final items = row['items'] as List? ?? [];

                return AnimatedContainer(
                  duration: const Duration(milliseconds: 500),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: justReceived
                        ? Colors.green.shade50
                        : AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(
                      color: justReceived ? Colors.green : Colors.transparent,
                      width: justReceived ? 2 : 0,
                    ),
                  ),
                  child: Card(
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.card),
                    ),
                    clipBehavior: Clip.antiAlias,
                    elevation: 0,
                    color: Colors.transparent,
                    child: ExpansionTile(
                      title: Row(
                        children: [
                          Icon(
                            justReceived
                                ? Icons.check_circle
                                : Icons.local_shipping_rounded,
                            color: justReceived
                                ? Colors.green
                                : AppColors.accent,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    color: justReceived
                                        ? Colors.green.shade700
                                        : AppColors.black,
                                  ),
                                ),
                                if (row['posting_date'] != null)
                                  Text(
                                    row['posting_date'].toString(),
                                    style: const TextStyle(
                                      color: AppColors.midGray,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (!justReceived)
                            RowSyncIcon(fromCache: _pendingFromCache),
                        ],
                      ),
                      children: [
                        const Divider(height: 1),
                        Container(
                          padding: const EdgeInsets.all(16),
                          color: AppColors.lightGray.withValues(alpha: 0.3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'الأصناف المستلمة (تأكد من الكمية في حالة النواقص):',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.midGray,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 12),
                              ...items.map((item) {
                                if (item is! Map) return const SizedBox();
                                final itemCode =
                                    item['item_code']?.toString() ?? '';
                                final itemName =
                                    item['item_name']?.toString() ?? itemCode;
                                final originalQty =
                                    (item['qty'] as num?)?.toDouble() ?? 0.0;
                                final currentQty =
                                    _transferQuantities[name]?[itemCode] ?? 0.0;

                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          itemName,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        decoration: BoxDecoration(
                                          color: AppColors.white,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: AppColors.lightGray,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              icon: const Icon(
                                                Icons.remove,
                                                size: 18,
                                                color: AppColors.midGray,
                                              ),
                                              onPressed: currentQty > 0
                                                  ? () {
                                                      setState(
                                                        () =>
                                                            _transferQuantities[name]?[itemCode] =
                                                                currentQty - 1,
                                                      );
                                                    }
                                                  : null,
                                              constraints: const BoxConstraints(
                                                minWidth: 36,
                                                minHeight: 36,
                                              ),
                                              padding: EdgeInsets.zero,
                                            ),
                                            EditableQuantity(
                                              value: currentQty,
                                              maximum: originalQty,
                                              allowZero: true,
                                              onChanged: (qty) => setState(
                                                () =>
                                                    _transferQuantities[name]?[itemCode] =
                                                        qty,
                                              ),
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.add,
                                                size: 18,
                                                color: AppColors.accent,
                                              ),
                                              onPressed:
                                                  currentQty < originalQty
                                                  ? () {
                                                      setState(
                                                        () =>
                                                            _transferQuantities[name]?[itemCode] =
                                                                currentQty + 1,
                                                      );
                                                    }
                                                  : null,
                                              constraints: const BoxConstraints(
                                                minWidth: 36,
                                                minHeight: 36,
                                              ),
                                              padding: EdgeInsets.zero,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 16),
                              if (justReceived)
                                const Center(
                                  child: Text(
                                    'تم تأكيد الاستلام بنجاح',
                                    style: TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                )
                              else
                                SwipeGate(
                                  enabled: !receiving,
                                  child: SwipeToConfirmButton(
                                    label: 'اسحب لتأكيد الاستلام',
                                    confirmedLabel: 'تم التأكيد',
                                    onConfirmed: () => _receiveTransfer(name),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildCompletedTransfersTab() {
    if (_loadingCompleted) return const LoadingIndicator();
    if (_completedError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _completedError!,
            style: const TextStyle(color: AppColors.danger),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _loadCompletedTransfers,
      child: _completedTransfers.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(20),
              children: [_emptyCard('لم تقم باستلام أي شحنات سابقة')],
            )
          : ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: _completedTransfers.length,
              itemBuilder: (context, index) {
                final row = _completedTransfers[index];
                final name = row['name'] as String;
                final items = row['items'] as List? ?? [];

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    side: BorderSide(color: Colors.green.shade200, width: 1),
                  ),
                  clipBehavior: Clip.antiAlias,
                  elevation: 0,
                  color: AppColors.white,
                  child: ExpansionTile(
                    title: Row(
                      children: [
                        const Icon(Icons.check_circle, color: Colors.green),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: Colors.green.shade800,
                                ),
                              ),
                              if (row['posting_date'] != null)
                                Text(
                                  row['posting_date'].toString(),
                                  style: const TextStyle(
                                    color: AppColors.midGray,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    children: [
                      const Divider(height: 1),
                      Container(
                        padding: const EdgeInsets.all(16),
                        color: AppColors.lightGray.withValues(alpha: 0.3),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: items.map((item) {
                            if (item is! Map) return const SizedBox();
                            final itemCode =
                                item['item_code']?.toString() ?? '';
                            final itemName =
                                item['item_name']?.toString() ?? itemCode;
                            final qty =
                                (item['qty'] as num?)?.toDouble() ?? 0.0;

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      itemName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                  Text(
                                    qty.toStringAsFixed(
                                      qty.truncateToDouble() == qty ? 0 : 2,
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Widget _emptyCard(String text) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Center(
        child: Text(text, style: const TextStyle(color: AppColors.midGray)),
      ),
    );
  }

  Widget _errorRow() {
    return Row(
      children: [
        const Icon(
          Icons.error_outline_rounded,
          color: AppColors.danger,
          size: 16,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _error!,
            style: const TextStyle(color: AppColors.danger, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
