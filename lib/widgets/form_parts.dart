import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/money.dart';
import 'editable_quantity.dart';

/// The title of one step of a form: its number until the step is complete,
/// then a tick.
class FormStep extends StatelessWidget {
  const FormStep(this.number, this.title, {super.key, this.done = false});

  final int number;
  final String title;
  final bool done;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      header: true,
      label: '$number، $title${done ? '، مكتمل' : ''}',
      excludeSemantics: true,
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? AppColors.accent : AppColors.white,
              border: Border.all(color: AppColors.accentInk, width: 1.5),
            ),
            child: done
                ? Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: AppColors.on(AppColors.accent),
                  )
                : Text(
                    '$number',
                    style: TextStyle(
                      height: 1.2,
                      color: AppColors.accentInk,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The name of a field, over it.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.optional = false});

  final String text;
  final bool optional;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text.rich(
      TextSpan(
        text: text,
        children: [
          if (optional)
            const TextSpan(
              text: ' (اختياري)',
              style: TextStyle(
                color: AppColors.midGray,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    ),
  );
}

/// A field that is chosen from a list: [hint] until there is a [value].
class PickerField extends StatelessWidget {
  const PickerField({
    super.key,
    required this.icon,
    required this.hint,
    required this.value,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String hint;
  final String? value;

  /// Null where the value is given and cannot be changed.
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.field),
      side: const BorderSide(color: AppColors.line),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(icon, color: AppColors.accentInk),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value ?? hint,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: value == null
                        ? FontWeight.w500
                        : FontWeight.w700,
                    color: value == null ? AppColors.midGray : AppColors.black,
                  ),
                ),
              ),
              if (busy)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (onTap != null)
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: AppColors.midGray,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The button that puts one more thing in the document.
class AddButton extends StatelessWidget {
  const AddButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.add_rounded),
    label: Text(label),
    style: OutlinedButton.styleFrom(
      backgroundColor: AppColors.white,
      minimumSize: const Size.fromHeight(52),
    ),
  );
}

/// What is known about the chosen customer, in one quiet card.
class FactsCard extends StatelessWidget {
  const FactsCard(this.facts, {super.key, this.footer});

  /// A name and its value; what has no value is left out.
  final List<(String, String?)> facts;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final known = [
      for (final f in facts)
        if (f.$2 != null) f,
    ];
    if (known.isEmpty && footer == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadius.field),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (name, value) in known)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      color: AppColors.midGray,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      value!,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ?footer,
        ],
      ),
    );
  }
}

/// One item of an invoice or an order, with buttons a thumb can hit.
class ItemLineCard extends StatelessWidget {
  const ItemLineCard({
    super.key,
    required this.name,
    required this.quantity,
    this.price,
    this.priceNote,
    this.priced = true,
    required this.onQuantity,
    required this.onRemove,
    this.maximum,
    this.fixed = false,
    this.more = const [],
  });

  final String name;
  final double quantity;
  final num? price;

  /// Why there is no [price].
  final String? priceNote;

  /// False where only the quantity counts, such as a material request.
  final bool priced;
  final ValueChanged<double> onQuantity;
  final VoidCallback onRemove;
  final double? maximum;

  /// The quantity follows something else, such as the serial numbers.
  final bool fixed;
  final List<Widget> more;

  @override
  Widget build(BuildContext context) {
    final unit = price;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.field),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'حذف الصنف',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.danger,
                ),
                onPressed: onRemove,
              ),
            ],
          ),
          Row(
            children: [
              _step(
                Icons.remove_rounded,
                'إنقاص الكمية',
                !fixed && quantity > 1 ? () => onQuantity(quantity - 1) : null,
              ),
              EditableQuantity(
                value: quantity,
                maximum: maximum,
                enabled: !fixed,
                onChanged: onQuantity,
              ),
              _step(
                Icons.add_rounded,
                'زيادة الكمية',
                !fixed && (maximum == null || quantity < maximum!)
                    ? () => onQuantity(quantity + 1)
                    : null,
              ),
              const SizedBox(width: 8),
              if (priced)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          unit == null
                              ? priceNote ?? 'السعر غير متاح'
                              : '${formatMoney(unit * quantity)} ج.م',
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: unit == null ? 12 : 16,
                            fontWeight: FontWeight.w800,
                            color: unit == null
                                ? AppColors.warning
                                : AppColors.black,
                          ),
                        ),
                        if (unit != null)
                          Text(
                            'سعر الوحدة ${formatMoney(unit)}',
                            style: const TextStyle(
                              color: AppColors.midGray,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          ...more,
        ],
      ),
    );
  }

  static Widget _step(IconData icon, String label, VoidCallback? onPressed) =>
      IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(44),
          foregroundColor: AppColors.accentInk,
          backgroundColor: AppColors.accent.withValues(alpha: 0.10),
          disabledBackgroundColor: AppColors.lightGray,
        ),
      );
}

/// The sum of the document.
class TotalCard extends StatelessWidget {
  const TotalCard({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    decoration: BoxDecoration(
      color: AppColors.deep,
      borderRadius: BorderRadius.circular(AppRadius.field),
    ),
    child: Row(
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Fields that are rarely needed, folded under one line until asked for.
class MoreFields extends StatefulWidget {
  const MoreFields({
    super.key,
    required this.title,
    required this.children,
    this.open = false,
  });

  final String title;
  final List<Widget> children;

  /// Something in it is already filled in.
  final bool open;

  @override
  State<MoreFields> createState() => _MoreFieldsState();
}

class _MoreFieldsState extends State<MoreFields> {
  bool? _chosen;

  @override
  Widget build(BuildContext context) {
    final open = _chosen ?? widget.open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: open,
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.field),
            onTap: () => setState(() => _chosen = !open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        color: AppColors.accentInk,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: AppColors.accentInk,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open) ...widget.children,
      ],
    );
  }
}

/// The button that ends a form, and above it what is still to be filled in.
class SubmitBar extends StatelessWidget {
  const SubmitBar({
    super.key,
    required this.missing,
    required this.enabled,
    required this.child,
  });

  /// The names of the fields that are still empty.
  final List<String> missing;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
    decoration: const BoxDecoration(
      color: AppColors.white,
      border: Border(top: BorderSide(color: AppColors.line)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'يُرجى استكمال: ${missing.join('، ')}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.warning,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Opacity(
          opacity: enabled ? 1 : 0.4,
          child: IgnorePointer(ignoring: !enabled, child: child),
        ),
      ],
    ),
  );
}
