import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../utils/money.dart';
import '../widgets/refusal_card.dart';
import '../widgets/leave_guard.dart';
import '../widgets/attachment_field.dart';
import '../widgets/form_parts.dart';
import '../utils/attachment_draft.dart';
import '../utils/arabic_search.dart';
import '../local_db/sync_job_type.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import '../services/sync_engine.dart';
import '../services/sync_status_service.dart';
import '../theme/app_theme.dart';
import '../utils/erp_error_handling.dart';
import '../utils/receipt_allocation.dart';
import '../widgets/search_picker.dart';
import '../widgets/log_visit_prompt.dart';
import '../widgets/swipe_to_confirm_button.dart';
import 'document_detail_screen.dart';
import 'treasury_screen.dart';

/// Payment Entry screen — "تحصيل من عميل".
///
/// Flow: pick customer → `GET .../customer.make_payment_entry` (confirmed,
/// `source_name` required) for the draft's base fields (party/company/
/// accounts) → `GET .../payment_entry.get_outstanding_reference_documents`
/// (confirmed, `args` required) for the customer's outstanding invoices,
/// shown as a checklist, all ticked → rep enters the total collected amount
/// and may untick some → the amount is spread over the ticked documents,
/// oldest due first (see receipt_allocation.dart). Whatever is not spread the
/// server takes from the oldest debts itself, unless the rep marks the
/// receipt «دفعة مقدمة».
class PaymentEntryScreen extends StatefulWidget {
  const PaymentEntryScreen({
    super.key,
    this.presetCustomer,
    this.presetInvoice,
    this.presetTerm,
  });

  /// لو جايين من زرار "الذهاب للتحصيل" (شاشة تسجيل الزيارة، غرض "تحصيل")
  /// — يبدأ الشاشة على طول بالعميل ده محمّل بدل ما يدور عليه تاني.
  final PickedRecord? presetCustomer;
  final String? presetInvoice, presetTerm;

  @override
  State<PaymentEntryScreen> createState() => _PaymentEntryScreenState();
}

class _PaymentEntryScreenState extends State<PaymentEntryScreen> {
  PickedRecord? _customer;
  Map<String, dynamic>? _draftDoc;
  List<OutstandingDocument> _outstanding = [];
  final Set<String> _selectedKeys = {};

  /// Invoices still waiting for approval, and the one the money is for.
  List<WaitingInvoice> _waiting = [];
  WaitingInvoice? _forInvoice;
  final _amountController = TextEditingController();

  /// رقم الإيصال الورقي — إجباري في التطبيق (مش على مستوى السيرفر عمدًا،
  /// نفس منطق رقم الفاتورة الورقية) لضمان تطابق كل تحصيل رقمي مع إيصاله
  /// الورقي الحقيقي.
  final _receiptNumberController = TextEditingController();

  /// Which real, company-owned cash box/bank account/e-wallet this
  /// collection actually went into — optional (the server has its own
  /// default `mode_of_payment`/`paid_to` if the rep skips it), but when
  /// set it overrides both fields on submit so the money is attributed to
  /// the correct account instead of a generic default.
  TreasuryInfo? _treasury;

  /// «دفعة مقدمة»: the server takes nothing from the debt.
  bool _advance = false;

  bool _loadingDraft = false;
  bool _submitting = false;
  bool _lastSubmitWasQueued = false;
  String? _error;
  String? _outstandingError;

  @override
  void initState() {
    super.initState();
    final preset = widget.presetCustomer;
    if (preset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _selectCustomer(preset);
      });
    }
  }

  final _attachments = AttachmentDraft();

  @override
  void dispose() {
    _amountController.dispose();
    _receiptNumberController.dispose();
    // Still being saved: the files are on their way to the queue.
    if (!_submitting) _attachments.dispose();
    super.dispose();
  }

  /// Deliberately no client-side `account_manager` filter — see
  /// SalesOrderScreen._pickCustomer for why.
  Future<void> _pickCustomer() async {
    List<String> territories;
    try {
      territories = await ErpService.getExpandedUserTerritories();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تحديد مناطقك - تحقق من الاتصال بالإنترنت'),
        ),
      );
      return;
    }
    if (!mounted) return;
    String? territoryFilter;

    final result = await showSearchPicker(
      context: context,
      title: 'اختر العميل',
      hintText: 'ابحث باسم العميل...',
      search: (query) async {
        // See SalesOrderScreen._pickCustomer for why `territories` IS
        // auto-applied here as the load-bearing filter.
        final filters = <List<dynamic>>[
          if (query.isNotEmpty) ['customer_name', 'like', arabicLike(query)],
          if (territoryFilter != null)
            ['territory', '=', territoryFilter]
          else if (territories.length == 1)
            ['territory', '=', territories.first]
          else if (territories.isNotEmpty)
            ['territory', 'in', territories],
        ];

        final list = await CacheService.getSearchListCached(
          cacheDoctype: 'Customer_master',
          query: query,
          fetch: () => ErpService.getList(
            'Customer',
            filters: filters.isEmpty ? null : filters,
            fields: const [
              'name',
              'customer_name',
              'territory',
              'disabled',
              'is_frozen',
            ],
            limit: 100,
          ),
          searchFilter: (row) {
            final terr = (row['territory'] ?? '').toString();
            if (territoryFilter != null && terr != territoryFilter) {
              return false;
            }
            if (territoryFilter == null &&
                territories.length == 1 &&
                terr != territories.first) {
              return false;
            }
            if (territoryFilter == null &&
                territories.isNotEmpty &&
                territories.length > 1 &&
                !territories.contains(terr)) {
              return false;
            }
            return true;
          },
        );
        return list
            .map(
              (c) => PickedRecord(
                name: c['name'] as String,
                label: (c['customer_name'] as String?) ?? c['name'] as String,
                subtitle: ErpService.customerPickerSubtitle(
                  c,
                  prefix: c['territory'] as String?,
                ),
                // Collection and account settlement remain available for
                // disabled customers; only new sales are blocked.
                enabled: true,
              ),
            )
            .toList();
      },
      actionsBuilder: territories.length <= 1
          ? null
          : (pickerContext, refresh) => [
              IconButton(
                icon: const Icon(Icons.tune_rounded),
                tooltip: territoryFilter == null
                    ? 'تصفية بخط السير'
                    : 'خط السير: $territoryFilter',
                onPressed: () async {
                  final picked = await showSearchPicker(
                    context: pickerContext,
                    title: 'اختر خط السير',
                    search: (q) async => territories
                        .where((t) => arabicMatches(t, q))
                        .map((t) => PickedRecord(name: t, label: t))
                        .toList(),
                  );
                  if (picked == null) return;
                  territoryFilter = picked.name;
                  refresh();
                },
              ),
            ],
    );

    if (result == null) return;
    await _selectCustomer(result);
  }

  /// يصحح `dueDate` لكل صف بمقارنته بجدول `payment_schedule` الحقيقي على
  /// الفاتورة نفسها — واحدة `getDoc` لكل فاتورة مختلفة ظاهرة في القائمة
  /// (مش لكل صف)، بأفضل مجهود (لو فشلت فاتورة معينة، صفوفها تفضل بتاريخها
  /// الأصلي بدل ما توقف القائمة كلها).
  Future<List<OutstandingDocument>> _correctDueDatesFromPaymentSchedule(
    List<OutstandingDocument> rows,
  ) async {
    final invoiceNames = rows
        .where((r) => r.voucherType == 'Sales Invoice')
        .map((r) => r.voucherNo)
        .toSet();
    if (invoiceNames.isEmpty) return rows;

    // voucherNo -> (paymentTerm -> dueDate)
    final schedules = <String, Map<String, String>>{};
    for (final name in invoiceNames) {
      try {
        final doc = await ErpService.getDoc('Sales Invoice', name);
        final schedule = doc['payment_schedule'];
        if (schedule is! List) continue;
        final byTerm = <String, String>{};
        for (final entry in schedule) {
          if (entry is! Map) continue;
          final term = entry['payment_term'] as String?;
          final due = entry['due_date'] as String?;
          if (term != null && due != null) byTerm[term] = due;
        }
        schedules[name] = byTerm;
      } catch (_) {
        // Best-effort — هذه الفاتورة تفضل بتاريخها القديم (الإجمالي) بدل
        // ما نمنع عرض بقية القائمة.
      }
    }

    return rows.map((r) {
      final term = r.paymentTerm;
      String? realDate;
      if (term != null) {
        final byTerm = schedules[r.voucherNo];
        if (byTerm != null) realDate = byTerm[term];
      }
      if (realDate == null || realDate == r.dueDate) return r;
      return OutstandingDocument(
        voucherType: r.voucherType,
        voucherNo: r.voucherNo,
        outstandingAmount: r.outstandingAmount,
        dueDate: realDate,
        paymentTerm: r.paymentTerm,
      );
    }).toList();
  }

  /// المنطق المشترك لما العميل يتحدد — سواء من البحث اليدوي فوق، أو من
  /// [PaymentEntryScreen.presetCustomer] لما نيجي من زرار "الذهاب للتحصيل"
  /// في شاشة تسجيل الزيارة.
  Future<void> _selectCustomer(PickedRecord result) async {
    setState(() {
      _customer = result;
      _draftDoc = null;
      _outstanding = [];
      _outstandingError = null;
      _waiting = [];
      _forInvoice = null;
      _selectedKeys.clear();
      _advance = false;
      _amountController.clear();
      _loadingDraft = true;
      _error = null;
    });

    try {
      final draft = await ErpService.makePaymentEntryFromCustomer(result.name);
      if (!mounted || _customer?.name != result.name) return;
      final company = draft['company'] as String?;

      List<OutstandingDocument> outstanding = [];
      String? outstandingError;
      if (company != null) {
        try {
          final raw = await ErpService.getOutstandingReferenceDocuments(
            party: result.name,
            partyAccount: draft['paid_from'] as String?,
            company: company,
          );
          // ERPNext يرجّع صف منفصل لكل شرط دفع في الفاتورة (لو مقسّمة على
          // دفعات) — كلهم بنفس voucher_no بس بـpayment_term مختلف. **لازم
          // نفضل عارضينهم منفصلين** لأن `Payment Entry` نفسه بيرفض التسجيل
          // من غير `payment_term` محدد لكل صف مرجع لما تخصيص شرط الدفع
          // مفعّل على الفاتورة (اتأكد حي: تجميعهم في صف واحد كان بيكسر
          // التحصيل بـ"لديه تخصيص بناءً على شرط الدفع ممكّن").
          outstanding = raw
              .map((doc) {
                if (doc is! Map) return null;
                final map = Map<String, dynamic>.from(doc);
                final voucherNo = (map['voucher_no'] ?? map['reference_name'])
                    ?.toString();
                final outstandingAmount =
                    map['outstanding_amount'] ?? map['amount'];
                if (voucherNo == null || outstandingAmount is! num) return null;
                return OutstandingDocument(
                  voucherType:
                      (map['voucher_type'] ??
                              map['reference_doctype'] ??
                              'Sales Invoice')
                          .toString(),
                  voucherNo: voucherNo,
                  outstandingAmount: outstandingAmount,
                  dueDate: map['due_date'] as String?,
                  paymentTerm: map['payment_term'] as String?,
                );
              })
              .whereType<OutstandingDocument>()
              .toList();

          // اتأكد حي: `due_date` الراجع من get_outstanding_reference_documents
          // بيكرر نفس التاريخ (تاريخ الفاتورة الإجمالي) لكل شروط الدفع —
          // مش التاريخ الحقيقي لكل شرط. التواريخ الصح موجودة بس في
          // `payment_schedule` بتاع الفاتورة نفسها (نفس الجدول المعروض في
          // شاشة الفاتورة وERPNext Desk). بنجيبها ونصحح بيها.
          outstanding = await _correctDueDatesFromPaymentSchedule(outstanding);

          // المتأخرة (استحقاقها فات) فوق ومتعلّم عليها، غير المستحقة لسه
          // تحت عادي — بدون إخفاء أي حاجة، كل المستحق بيفضل ظاهر.
          outstanding.sort((a, b) {
            if (a.isOverdue != b.isOverdue) {
              return a.isOverdue ? -1 : 1;
            }
            return (a.dueDate ?? '').compareTo(b.dueDate ?? '');
          });
        } catch (e) {
          // مش هيوقف تسجيل التحصيل (المندوب لسه يقدر يدخل مبلغ ويحصّله)،
          // بس لازم يبان — سكوت هنا هو بالظبط اللي خلى عطل حقيقي (نقص
          // party_account) يتفسّر غلط كـ"مفيش فواتير مستحقة" لفترة طويلة.
          outstandingError = e is ErpException && e.isConnectivityFailure
              ? 'لا يوجد اتصال. سيُوزَّع المبلغ تلقائيًا على أقدم المستحقات '
                    'عند إرسال التحصيل.'
              : 'تعذر تحميل الفواتير المستحقة: ${errorText(e)}';
        }
      }

      setState(() {
        _draftDoc = draft;
        _outstanding = outstanding;
        if (result.name == widget.presetCustomer?.name &&
            widget.presetInvoice != null) {
          final selected = outstanding.where(
            (i) =>
                i.voucherType == 'Sales Invoice' &&
                i.voucherNo == widget.presetInvoice &&
                (widget.presetTerm == null ||
                    i.paymentTerm == widget.presetTerm),
          );
          _selectedKeys.addAll(selected.map((i) => i.key));
          if (selected.isNotEmpty) {
            _amountController.text = selected
                .fold<num>(0, (a, b) => a + b.outstandingAmount)
                .toStringAsFixed(2);
          }
        }
        // Everything is ticked, unless the rep came to collect one invoice.
        if (_selectedKeys.isEmpty) {
          _selectedKeys.addAll(outstanding.map((i) => i.key));
        }
        _outstandingError = outstandingError;
      });
      unawaited(_showWaiting(result.name));
    } catch (e) {
      if (!mounted) return;
      final message = handleErpError(context, e);
      if (message == null) return;
      setState(() => _error = message);
    } finally {
      if (mounted) setState(() => _loadingDraft = false);
    }
  }

  /// Comes after the form, which a weak connection must not hold back.
  Future<void> _showWaiting(String customer) async {
    final waiting = await _loadWaiting(customer);
    if (!mounted ||
        _submitting ||
        _draftDoc == null ||
        _customer?.name != customer) {
      return;
    }
    final wanted =
        customer == widget.presetCustomer?.name &&
            _amountController.text.trim().isEmpty
        ? waiting.where((i) => i.name == widget.presetInvoice).firstOrNull
        : null;
    setState(() {
      _waiting = waiting;
      if (wanted != null) _takeFor(wanted);
    });
  }

  /// Nothing when they cannot be known: the receipt is taken as before, and
  /// the server still settles the invoice from it at the approval.
  Future<List<WaitingInvoice>> _loadWaiting(String customer) async {
    var rows = const <Map<String, dynamic>>[];
    try {
      if (!await ErpService.mayBeFieldSite) return const [];
      final result = await CacheService.getListCached(
        cacheDoctype: 'WaitingInvoices',
        cacheKey: customer,
        fetch: () async => rows = [
          for (final row in await ErpService.callMethodList(
            '/api/method/red_app.invoice_settlement.waiting',
            params: {'customer': customer},
          ))
            Map<String, dynamic>.from(row as Map),
        ],
      );
      rows = result.rows;
    } catch (_) {
      // What the server sent is shown even if it could not be kept.
    }
    return [for (final row in rows) ?WaitingInvoice.of(row)];
  }

  void _takeFor(WaitingInvoice invoice) {
    _forInvoice = invoice;
    _advance = false;
    _selectedKeys.clear();
    if (invoice.left > 0) {
      _amountController.text = invoice.left.toStringAsFixed(2);
    }
  }

  void _toggleWaiting(WaitingInvoice invoice) {
    if (_forInvoice?.name == invoice.name) return _setAdvance(false);
    setState(() => _takeFor(invoice));
  }

  void _toggleInvoice(String key) {
    setState(() {
      _advance = false;
      _forInvoice = null;
      if (!_selectedKeys.remove(key)) _selectedKeys.add(key);
    });
  }

  void _selectAll() => _setAdvance(false);

  /// An advance pays no document; without it all are ticked again.
  void _setAdvance(bool value) {
    setState(() {
      _advance = value;
      _forInvoice = null;
      _selectedKeys.clear();
      if (!value) _selectedKeys.addAll(_outstanding.map((i) => i.key));
    });
  }

  num get _enteredAmount => double.tryParse(_amountController.text.trim()) ?? 0;

  Map<String, num> get _allocations =>
      spreadReceipt(_enteredAmount, _outstanding, _selectedKeys);

  num get _totalAllocated => _allocations.values.fold(0, (a, b) => a + b);

  /// `false` هنا معناها فشل حقيقي — [SwipeToConfirmButton] بيعكسها كحالة
  /// حمراء بدل ما يفترض النجاح لمجرد إن حركة السحب خلصت (كان ده العطل
  /// الحقيقي المؤكد: "خطأ غير متوقع" بيظهر تحت زرار أخضر "تم التحصيل").
  Future<bool> _submit() async {
    // No ticked document (or money left after them) is allowed: the server
    // spreads the rest over the oldest debts, then keeps it as an advance.
    if (_draftDoc == null || _enteredAmount <= 0) {
      return false;
    }

    setState(() {
      _submitting = true;
      _error = null;
      _lastSubmitWasQueued = false;
    });

    // Declared outside the `try` so `catch` can still reach it to enqueue
    // an offline job.
    Map<String, dynamic>? payload;
    final allTicked =
        !_advance &&
        _forInvoice == null &&
        _outstanding.every((i) => _selectedKeys.contains(i.key));
    final submittedCustomer = _customer;
    final submittedReceipt = _receiptNumberController.text.trim();
    try {
      payload = Map<String, dynamic>.from(_draftDoc!);
      if (await ErpService.mayBeFieldSite) {
        payload['custom_mobile_receipt_key'] = ErpService.newRequestKey();
      }
      payload['paid_amount'] = _enteredAmount;
      payload['received_amount'] = _enteredAmount;
      fillReceipt(
        payload,
        documents: _outstanding,
        shares: _allocations,
        advance: _advance,
        forInvoice: _forInvoice?.name,
      );
      payload['custom_رقم_الإيصال_الورقي'] = _receiptNumberController.text
          .trim();
      final treasury = _treasury;
      if (treasury != null) {
        if (treasury.modeOfPayment != null) {
          payload['mode_of_payment'] = treasury.modeOfPayment;
        }
        if (treasury.account != null) payload['paid_to'] = treasury.account;
      }

      void resetForm() {
        _customer = null;
        _treasury = null;
        _draftDoc = null;
        _outstanding = [];
        _waiting = [];
        _forInvoice = null;
        _selectedKeys.clear();
        _advance = false;
        _amountController.clear();
        _receiptNumberController.clear();
      }

      // كل الحقول هنا مبنية من بيانات محلية بالفعل (`_draftDoc` كان اتحمّل
      // وقت اختيار العميل) — مفيش أي resolve حي مطلوب وقت الإرسال، فالتحصيل
      // ده أبسط من الطلبية/الفاتورة في الطابور: مجرد createDoc واحد وبس.
      if (!SyncStatusService().isOnline) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.paymentEntryCreate,
            payload: receiptToQueue(payload!, allTicked: allTicked),
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        await SwipeToConfirmButton.celebrate();
        if (!mounted) return true;
        setState(resetForm);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يوجد اتصال - تم حفظ التحصيل وسيُرسل تلقائيًا'),
          ),
        );
        if (submittedCustomer != null) {
          await promptLogVisit(
            context,
            customer: submittedCustomer.name,
            territory: submittedCustomer.subtitle,
            referenceDoctype: 'Payment Entry',
            visitType: 'تحصيل',
            receiptNumber: submittedReceipt,
          );
        }
        return true;
      }

      // A draft Payment Entry has no accounting effect.  Create and submit
      // it as one user operation so the linked invoice outstanding/GL is
      // updated immediately.  Keep submission errors out of the generic
      // offline-enqueue catch below: once create succeeded, queueing the
      // original payload would create a duplicate receipt on retry.
      final atomic = payload.containsKey('custom_mobile_receipt_key');
      final created = atomic
          ? await ErpService.collect(payload)
          : await ErpService.createDoc('Payment Entry', payload);
      final createdName = created['name'] as String?;
      if (createdName == null) {
        throw const ErpException(
          'تم إنشاء التحصيل لكن لم يُرجع الخادم رقم السند.',
          serverRejected: true,
        );
      }
      await _attachments.attachTo('Payment Entry', createdName);
      try {
        if (!atomic) await ErpService.submitDoc('Payment Entry', createdName);
      } catch (e) {
        if (!mounted) return false;
        final message = handleErpError(context, e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تم حفظ سند $createdName كمسودة، لكن تعذر ترحيله. ${message ?? ''}',
            ),
          ),
        );
        context.push(documentDetailRoute('Payment Entry', createdName));
        return false;
      }

      // What was collected can be spent, even if the connection drops now.
      if (treasury != null) unawaited(fetchTreasuryBalances([treasury.name]));

      await SwipeToConfirmButton.celebrate();
      if (!mounted) return true;
      setState(resetForm);

      if (submittedCustomer != null) {
        await promptLogVisit(
          context,
          customer: submittedCustomer.name,
          territory: submittedCustomer.subtitle,
          referenceDoctype: 'Payment Entry',
          referenceName: createdName,
          visitType: 'تحصيل',
          receiptNumber: submittedReceipt,
        );
      }
      if (!mounted) return true;
      context.push(documentDetailRoute('Payment Entry', createdName));
      return true;
    } catch (e) {
      final capturedPayload = payload;
      if (e is ErpException &&
          e.isConnectivityFailure &&
          capturedPayload != null) {
        await _attachments.handOver(
          (files) => SyncEngine().enqueue(
            type: SyncJobType.paymentEntryCreate,
            payload: receiptToQueue(capturedPayload, allTicked: allTicked),
            attachments: files,
          ),
        );
        _lastSubmitWasQueued = true;
        await SwipeToConfirmButton.celebrate();
        if (!mounted) return true;
        setState(() {
          _customer = null;
          _treasury = null;
          _draftDoc = null;
          _outstanding = [];
          _waiting = [];
          _forInvoice = null;
          _selectedKeys.clear();
          _advance = false;
          _amountController.clear();
          _receiptNumberController.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر الاتصال - تم حفظ التحصيل وسيُرسل تلقائيًا'),
          ),
        );
        if (submittedCustomer != null) {
          await promptLogVisit(
            context,
            customer: submittedCustomer.name,
            territory: submittedCustomer.subtitle,
            referenceDoctype: 'Payment Entry',
            visitType: 'تحصيل',
            receiptNumber: submittedReceipt,
          );
        }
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

  bool get _canSubmit =>
      _draftDoc != null &&
      !_submitting &&
      _treasury?.account != null &&
      _treasury?.modeOfPayment != null &&
      _enteredAmount.isFinite &&
      _enteredAmount > 0 &&
      _totalAllocated <= _enteredAmount + 0.005 &&
      _receiptNumberController.text.trim().isNotEmpty;

  Widget _waitingTile(WaitingInvoice invoice, bool chosen) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(AppRadius.card),
      border: chosen ? Border.all(color: AppColors.accent, width: 1.5) : null,
    ),
    child: Material(
      type: MaterialType.transparency,
      child: CheckboxListTile(
        value: chosen,
        onChanged: (_) => _toggleWaiting(invoice),
        activeColor: AppColors.accent,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          invoice.name,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        subtitle: Text(
          'الإجمالي: ${formatMoney(invoice.total)} | المتبقي: ${formatMoney(invoice.left)}'
          '${invoice.state == null ? '' : '\n${invoice.state}'}',
          style: const TextStyle(color: AppColors.midGray, fontSize: 11.5),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final allocations = _allocations;
    final totalAllocated = _totalAllocated;
    final unallocated = _enteredAmount - totalAllocated;
    final reserved = _forInvoice == null
        ? 0
        : _enteredAmount.clamp(0, _forInvoice!.left);
    final otherDebt = _advance || _forInvoice != null
        ? 0
        : _outstanding
              .where((i) => !_selectedKeys.contains(i.key))
              .fold<num>(0, (sum, i) => sum + i.outstandingAmount);
    final fromOthers = unallocated < otherDebt ? unallocated : otherDebt;

    return LeaveGuard(
      hasUnsaved: () =>
          !_submitting &&
          (_amountController.text.trim().isNotEmpty ||
              _receiptNumberController.text.trim().isNotEmpty ||
              _attachments.paths.isNotEmpty),
      child: Scaffold(
        backgroundColor: AppColors.lightGray,
        appBar: AppBar(title: const Text('تحصيل من عميل')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    FormStep(1, 'العميل', done: _customer != null),
                    PickerField(
                      icon: Icons.storefront_rounded,
                      hint: 'اختر العميل',
                      value: _customer?.label,
                      onTap: _pickCustomer,
                      busy: _loadingDraft,
                    ),
                    if (_draftDoc != null) ...[
                      if (_outstanding.isNotEmpty)
                        FactsCard([
                          (
                            'المستحق على العميل',
                            '${formatMoney(_outstanding.fold<num>(0, (sum, i) => sum + i.outstandingAmount))} ج.م',
                          ),
                        ]),
                      const SizedBox(height: 24),
                      FormStep(
                        2,
                        'بيانات التحصيل',
                        done:
                            _enteredAmount > 0 &&
                            _treasury != null &&
                            _receiptNumberController.text.trim().isNotEmpty,
                      ),
                      const FieldLabel('المبلغ المحصَّل'),
                      TextFormField(
                        controller: _amountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                        decoration: const InputDecoration(
                          hintText: '0.00',
                          suffixText: 'ج.م',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const FieldLabel('رقم الإيصال الورقي'),
                      TextFormField(
                        controller: _receiptNumberController,
                        decoration: const InputDecoration(
                          hintText: 'الرقم المدوَّن في الدفتر الورقي',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const FieldLabel('الخزنة المستلمة'),
                      PickerField(
                        icon: Icons.account_balance_wallet_rounded,
                        hint: 'اختر الخزنة التي استلمت المبلغ',
                        value: _treasury?.treasuryName,
                        onTap: () async {
                          final picked = await pickTreasury(context);
                          if (picked != null) {
                            setState(() => _treasury = picked);
                          }
                        },
                      ),
                      const SizedBox(height: 24),
                      FormStep(3, 'توزيع المبلغ', done: _enteredAmount > 0),
                      if (_enteredAmount > 0) ...[
                        const SizedBox(height: 8),
                        _AllocationSummary(
                          allocated: totalAllocated,
                          reserved: reserved,
                          fromOthers: fromOthers > 0.005 ? fromOthers : 0,
                          advance: unallocated - fromOthers - reserved > 0.005
                              ? unallocated - fromOthers - reserved
                              : 0,
                          debtUnknown:
                              _outstandingError != null &&
                              !_advance &&
                              _forInvoice == null,
                        ),
                      ],
                      if (!(_enteredAmount > 0))
                        const Text(
                          'يُخصم المبلغ تلقائيًا من المستحقات، بدءًا بالأقدم.',
                          style: TextStyle(
                            color: AppColors.midGray,
                            fontSize: 13,
                          ),
                        ),
                      MoreFields(
                        // Stays as it was when the summary above it appears.
                        key: const ValueKey('spread'),
                        title: 'تغيير طريقة التوزيع',
                        open: _waiting.isNotEmpty || _outstandingError != null,
                        children: [
                          Material(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            clipBehavior: Clip.antiAlias,
                            child: CheckboxListTile(
                              value: _advance,
                              onChanged: (value) => _setAdvance(value ?? false),
                              activeColor: AppColors.accent,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: const Text(
                                'دفعة مقدمة',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              subtitle: const Text(
                                'لا يُخصم المبلغ من المديونية الحالية',
                                style: TextStyle(
                                  color: AppColors.midGray,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ),
                          if (_waiting.isNotEmpty) ...[
                            const SizedBox(height: 24),
                            const Text(
                              'فواتير في انتظار الاعتماد',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'عند اختيار فاتورة يُحجز المبلغ لها، ويُخصم منها تلقائيًا عند اعتمادها.',
                              style: TextStyle(
                                color: AppColors.midGray,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (final invoice in _waiting)
                              _waitingTile(
                                invoice,
                                _forInvoice?.name == invoice.name,
                              ),
                          ],
                          const SizedBox(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Expanded(
                                child: Text(
                                  'الفواتير المستحقة',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              if (_outstanding.isNotEmpty)
                                TextButton(
                                  onPressed: _selectAll,
                                  child: const Text('تحديد الكل'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (_outstandingError != null)
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.danger.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.card,
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: AppColors.danger,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _outstandingError!,
                                      style: const TextStyle(
                                        color: AppColors.danger,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else if (_outstanding.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: AppColors.white,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.card,
                                ),
                              ),
                              child: const Center(
                                child: Text(
                                  'لا توجد مستحقات - يُسجَّل المبلغ دفعة مقدمة',
                                  style: TextStyle(color: AppColors.midGray),
                                ),
                              ),
                            )
                          else
                            ..._outstanding.map((invoice) {
                              final selected = _selectedKeys.contains(
                                invoice.key,
                              );
                              final allocated = allocations[invoice.key];
                              final overdue = invoice.isOverdue;
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: BoxDecoration(
                                  color: overdue
                                      ? AppColors.danger.withValues(alpha: 0.06)
                                      : AppColors.white,
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.card,
                                  ),
                                  border: selected
                                      ? Border.all(
                                          color: AppColors.accent,
                                          width: 1.5,
                                        )
                                      : (overdue
                                            ? Border.all(
                                                color: AppColors.danger
                                                    .withValues(alpha: 0.4),
                                              )
                                            : null),
                                ),
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: CheckboxListTile(
                                    value: selected,
                                    onChanged: (_) =>
                                        _toggleInvoice(invoice.key),
                                    activeColor: AppColors.accent,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            invoice.paymentTerm != null
                                                ? '${invoice.voucherNo} | ${invoice.paymentTerm}'
                                                : invoice.voucherNo,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                        if (overdue)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.accent,
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                            ),
                                            child: const Text(
                                              'متأخرة',
                                              style: TextStyle(
                                                color: AppColors.white,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    subtitle: Text(
                                      'المستحق: ${invoice.outstandingAmount}'
                                      '${invoice.dueDate != null ? ' | الاستحقاق: ${invoice.dueDate}' : ''}'
                                      '${allocated != null ? '\nالمخصوم: ${formatMoney(allocated)}' : ''}',
                                      style: const TextStyle(
                                        color: AppColors.midGray,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ],
                    AttachmentField(draft: _attachments),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Row(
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
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SubmitBar(
                enabled: _canSubmit,
                missing: [
                  if (_customer == null) 'العميل',
                  if (_draftDoc != null) ...[
                    if (!(_enteredAmount > 0)) 'المبلغ',
                    if (_receiptNumberController.text.trim().isEmpty)
                      'رقم الإيصال الورقي',
                    if (_treasury == null) 'الخزنة',
                  ],
                ],
                child: SwipeToConfirmButton(
                  label: 'اسحب لتأكيد التحصيل',
                  autoResetAfter: const Duration(seconds: 2),
                  confirmedLabel: 'تم التحصيل',
                  onConfirmed: _submit,
                  wasQueued: () => _lastSubmitWasQueued,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows how the entered amount is split: what pays the ticked documents,
/// what the server will take from the unticked ones, and what stays on the
/// customer's account as an advance (دفعة مقدمة).
class _AllocationSummary extends StatelessWidget {
  const _AllocationSummary({
    required this.allocated,
    required this.reserved,
    required this.fromOthers,
    required this.advance,
    required this.debtUnknown,
  });

  final num allocated;

  /// Kept for the chosen invoice until it is approved.
  final num reserved;
  final num fromOthers;
  final num advance;

  /// The documents could not be loaded, so nobody knows here what is owed.
  final bool debtUnknown;

  @override
  Widget build(BuildContext context) {
    final note = debtUnknown
        ? 'يُخصم المبلغ من المستحقات بدءًا بالأقدم، وما زاد يُسجَّل دفعة مقدمة.'
        : fromOthers > 0
        ? 'لعدم خصم هذا الجزء من المستحقات، اختر «دفعة مقدمة».'
        : reserved > 0
        ? 'يُحجز المبلغ لهذه الفاتورة، ويُخصم منها تلقائيًا عند اعتمادها.'
        : advance > 0
        ? 'تُخصم الدفعة المقدمة من فواتير العميل القادمة.'
        : null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: advance > 0 && !debtUnknown
            ? AppColors.success.withValues(alpha: 0.08)
            : AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (allocated > 0)
            _line('يُخصم من الفواتير المستحقة', allocated, AppColors.black),
          if (reserved > 0)
            _line('محجوز للفاتورة المنتظرة', reserved, AppColors.success),
          if (fromOthers > 0)
            _line(
              'يُخصم من أقدم المستحقات الأخرى',
              fromOthers,
              AppColors.black,
            ),
          if (advance > 0 && !debtUnknown)
            _line('دفعة مقدمة لحساب العميل', advance, AppColors.success),
          if (note != null)
            Text(
              note,
              style: const TextStyle(color: AppColors.midGray, fontSize: 12.5),
            ),
        ],
      ),
    );
  }

  Widget _line(String label, num value, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
        Text(
          formatMoney(value),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13.5,
            color: color,
          ),
        ),
      ],
    ),
  );
}
