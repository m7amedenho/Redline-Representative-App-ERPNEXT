import 'package:flutter/material.dart';

import '../screens/treasury_screen.dart';
import '../theme/app_theme.dart';
import '../utils/money.dart';

/// The money a customer pays as the invoice is made, as it is being filled.
class InvoiceReceipt extends ChangeNotifier {
  InvoiceReceipt() {
    amount.addListener(notifyListeners);
  }

  final amount = TextEditingController();

  bool _on = false, _full = true;
  TreasuryInfo? _treasury;

  bool get on => _on;
  set on(bool value) => _set(() => _on = value);

  /// The whole invoice, whatever it comes to, instead of [amount].
  bool get full => _full;
  set full(bool value) => _set(() => _full = value);

  TreasuryInfo? get treasury => _treasury;
  set treasury(TreasuryInfo? value) => _set(() => _treasury = value);

  void _set(VoidCallback change) {
    change();
    notifyListeners();
  }

  /// What is collected of an invoice of [total], null while that is unknown.
  num? paidOf(num? total) => !_on
      ? 0
      : _full
      ? total == null
            ? null
            : (total * 100).round() / 100
      : num.tryParse(amount.text.trim());

  /// Why it cannot be saved like this, or null when it can.
  String? problem(num? total) {
    if (!_on) return null;
    final paid = paidOf(total);
    if (paid == null) {
      return _full
          ? 'إجمالي الفاتورة غير مكتمل. اختر «جزء منها» واكتب المبلغ.'
          : 'اكتب المبلغ المحصّل.';
    }
    if (!paid.isFinite || paid <= 0) return 'اكتب المبلغ المحصّل.';
    if (total != null && paid - total >= 0.005) {
      return 'المبلغ المحصّل أكبر من إجمالي الفاتورة.';
    }
    if (_treasury?.account == null || _treasury?.modeOfPayment == null) {
      return 'اختر الخزنة التي استلمت المبلغ.';
    }
    return null;
  }

  /// As `red_app.invoice_receipt.save` takes it.
  Map<String, dynamic>? toServer(num? total) => !_on
      ? null
      : {
          'amount': paidOf(total),
          'full': _full ? 1 : 0,
          'paid_to': _treasury?.account,
          'mode_of_payment': _treasury?.modeOfPayment,
        };

  Map<String, dynamic>? toDraft() => !_on
      ? null
      : {
          'full': _full,
          'amount': amount.text,
          if (_treasury case final t?)
            'treasury': {
              'name': t.name,
              'treasuryName': t.treasuryName,
              'modeOfPayment': t.modeOfPayment,
              'account': t.account,
            },
        };

  void restore(Object? draft) {
    if (draft is! Map) return;
    _on = true;
    _full = draft['full'] == true;
    amount.text = '${draft['amount'] ?? ''}';
    if (draft['treasury'] case final Map t) {
      _treasury = TreasuryInfo(
        name: t['name'] as String,
        treasuryName: t['treasuryName'] as String,
        modeOfPayment: t['modeOfPayment'] as String?,
        account: t['account'] as String?,
      );
    }
    notifyListeners();
  }

  void clear() {
    _on = false;
    _full = true;
    _treasury = null;
    amount.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }
}

class InvoiceReceiptCard extends StatelessWidget {
  const InvoiceReceiptCard({
    super.key,
    required this.receipt,
    required this.total,
    this.hasAdvance = false,
    this.pick = pickTreasury,
  });

  final InvoiceReceipt receipt;
  final num? total;

  /// ERPNext deducts no advance from an invoice paid on the spot.
  final bool hasAdvance;
  final Future<TreasuryInfo?> Function(BuildContext context) pick;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: receipt,
    builder: (context, _) {
      final paid = receipt.paidOf(total);
      final problem = receipt.problem(total);
      return Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              value: receipt.on,
              onChanged: (value) => receipt.on = value,
              activeThumbColor: AppColors.accent,
              secondary: Icon(Icons.payments_rounded, color: AppColors.accent),
              title: const Text(
                'التحصيل مع الفاتورة',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              subtitle: const Text(
                'فعّله إذا استلمت من العميل مبلغًا الآن',
                style: TextStyle(color: AppColors.midGray, fontSize: 12),
              ),
            ),
            if (receipt.on)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        _choice('كامل الفاتورة', true),
                        _choice('جزء منها', false),
                      ],
                    ),
                    if (!receipt.full) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: receipt.amount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'المبلغ المحصّل *',
                          hintText: '0.00',
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await pick(context);
                        if (picked != null) receipt.treasury = picked;
                      },
                      icon: const Icon(
                        Icons.account_balance_wallet_rounded,
                        size: 18,
                      ),
                      label: Text(
                        receipt.treasury?.treasuryName ?? 'اختر الخزنة *',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (problem != null)
                      Text(
                        problem,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 12.5,
                        ),
                      )
                    else
                      Text(
                        [
                          'المحصّل: ${formatMoney(paid!, 2)} ج.م',
                          if (total case final total?)
                            'المتبقي على الفاتورة: ${formatMoney(total - paid, 2)} ج.م',
                        ].join('\n'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          height: 1.7,
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      'يُسجَّل الدفع ضمن الفاتورة، ويُضاف إلى رصيد الخزنة عند اعتمادها.'
                      '${hasAdvance ? ' وتبقى الدفعة المقدمة في حساب العميل.' : ''}',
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
      );
    },
  );

  Widget _choice(String label, bool full) => ChoiceChip(
    label: Text(label),
    selected: receipt.full == full,
    onSelected: (_) => receipt.full = full,
    selectedColor: AppColors.accent.withValues(alpha: 0.15),
  );
}
