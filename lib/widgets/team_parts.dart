import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/home_trend.dart' show TrendMetric, TrendShape;
import '../utils/money.dart';
import '../utils/team_data.dart';
import 'trend_chart.dart';
import 'fold.dart';

/// A number with its name, and how it moved since the month before.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.note,
    this.change,
    this.moreIsBetter = true,
    this.warn = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? note;

  /// In percent.
  final int? change;
  final bool moreIsBetter;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final change = this.change;
    return Container(
      padding: const EdgeInsets.all(14),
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
              Icon(
                icon,
                size: 18,
                color: warn ? AppColors.warning : AppColors.accentInk,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: warn ? AppColors.warning : AppColors.black,
              ),
            ),
          ),
          if (change != null) ChangeLabel(change, moreIsBetter: moreIsBetter),
          if (note != null)
            Text(
              note!,
              style: const TextStyle(color: AppColors.midGray, fontSize: 12),
            ),
        ],
      ),
    );
  }
}

/// «+12% عن الشهر السابق».
class ChangeLabel extends StatelessWidget {
  const ChangeLabel(
    this.percent, {
    super.key,
    this.moreIsBetter = true,
    this.color,
  });

  final int percent;
  final bool moreIsBetter;

  /// Over a dark card.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final good = percent == 0 || (percent > 0) == moreIsBetter;
    final ink = color ?? (good ? AppColors.success : AppColors.danger);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          percent == 0
              ? Icons.trending_flat_rounded
              : percent > 0
              ? Icons.arrow_upward_rounded
              : Icons.arrow_downward_rounded,
          size: 15,
          color: ink,
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            '${percent.abs()}% عن الشهر السابق',
            style: TextStyle(
              color: ink,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// One choice out of a few, all of them in sight.
class PillBar<T> extends StatelessWidget {
  const PillBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final (value, label) in options)
        ChoiceChip(
          label: Text(label),
          selected: value == selected,
          showCheckmark: false,
          backgroundColor: AppColors.white,
          selectedColor: AppColors.accent,
          shape: const StadiumBorder(),
          side: const BorderSide(color: AppColors.line),
          labelStyle: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: value == selected
                ? AppColors.on(AppColors.accent)
                : AppColors.black,
          ),
          onSelected: (_) => onSelected(value),
        ),
    ],
  );
}

/// Two tiles a row, as high as the taller one; one a row with large writing.
class TileGrid extends StatelessWidget {
  const TileGrid(this.tiles, {super.key});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.textScalerOf(context).scale(10) > 13;
    final each = wide ? 1 : 2;
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += each)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: tiles[i]),
                  if (each == 2) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: i + 1 < tiles.length
                          ? tiles[i + 1]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A white card with a title, folded under it when [folded].
class TeamCard extends StatefulWidget {
  const TeamCard({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.folded = false,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final bool folded;

  @override
  State<TeamCard> createState() => _TeamCardState();
}

class _TeamCardState extends State<TeamCard>
    with AutomaticKeepAliveClientMixin {
  late bool _open = !widget.folded;

  /// One that was opened stays so when it is scrolled away and back.
  @override
  bool get wantKeepAlive => widget.folded && _open;

  void _turn() {
    setState(() => _open = !_open);
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _card();
  }

  Widget _card() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.field),
        side: const BorderSide(color: AppColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: widget.folded ? _turn : null,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(widget.icon, color: AppColors.accentInk, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (widget.folded)
                    FoldArrow(open: _open, color: AppColors.midGray),
                ],
              ),
            ),
          ),
          Fold(
            open: _open,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: widget.child,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The largest first, each with a bar against the first.
class RankList extends StatelessWidget {
  const RankList(this.rows, {super.key, this.empty = 'لا توجد بيانات'});

  final List<RankRow> rows;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Text(empty, style: const TextStyle(color: AppColors.midGray));
    }
    final most = rows.fold<num>(0, (m, r) => r.amount > m ? r.amount : m);
    return Column(
      children: [
        for (final row in rows)
          InkWell(
            onTap: row.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          row.label,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        row.value,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  if (row.note != null)
                    Text(
                      row.note!,
                      style: TextStyle(
                        color: row.warn ? AppColors.warning : AppColors.midGray,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: most <= 0 ? 0 : (row.amount / most).clamp(0, 1),
                      minHeight: 5,
                      color: row.warn ? AppColors.warning : AppColors.accent,
                      backgroundColor: AppColors.lightGray,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class RankRow {
  const RankRow({
    required this.label,
    required this.value,
    required this.amount,
    this.note,
    this.warn = false,
    this.onTap,
  });

  final String label;
  final String value;
  final num amount;
  final String? note;
  final bool warn;
  final VoidCallback? onTap;
}

/// The month day by day: sales, money or visits, whichever is chosen.
class DaysCard extends StatefulWidget {
  const DaysCard(this.days, {super.key, required this.currency});

  final List<Map<String, dynamic>> days;
  final String currency;

  @override
  State<DaysCard> createState() => _DaysCardState();
}

class _DaysCardState extends State<DaysCard> {
  var _metric = TrendMetric.sales;

  @override
  Widget build(BuildContext context) {
    final values = [
      for (final day in widget.days) day[_metric.name] as num? ?? 0,
    ];
    final visits = _metric == TrendMetric.visits;
    String written(num value) => visits
        ? '${value.toInt()}'
        : '${formatMoney(value, 0)} ${widget.currency}';
    final most = values.fold<num>(0, (m, v) => v > m ? v : m);
    final best = widget.days
        .where((d) => most > 0 && d[_metric.name] == most)
        .firstOrNull;
    String day(Object? date) {
      final parts = '$date'.split('-');
      return parts.length == 3
          ? '${int.parse(parts[2])}/${int.parse(parts[1])}'
          : '$date';
    }

    return TeamCard(
      icon: Icons.bar_chart_rounded,
      title: 'الحركة اليومية',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final metric in TrendMetric.values)
                ChoiceChip(
                  label: Text(metric.label),
                  selected: metric == _metric,
                  showCheckmark: false,
                  backgroundColor: AppColors.white,
                  selectedColor: AppColors.accent,
                  shape: const StadiumBorder(),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: metric == _metric
                        ? AppColors.on(AppColors.accent)
                        : AppColors.black,
                  ),
                  onSelected: (_) => setState(() => _metric = metric),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (most <= 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text(
                'لا توجد حركة مسجلة في هذا الشهر',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.midGray),
              ),
            )
          else ...[
            SizedBox(
              height: 120,
              child: Semantics(
                label:
                    '${_metric.label} يوميًا، الأعلى ${written(most)} يوم '
                    '${day(best?['date'])}',
                child: TrendChart(
                  values: values,
                  shape: TrendShape.bars,
                  color: AppColors.accentInk,
                  mark: AppColors.white,
                ),
              ),
            ),
            Row(
              children: [
                Text(
                  day(widget.days.first['date']),
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
                const Spacer(),
                Text(
                  day(widget.days.last['date']),
                  style: const TextStyle(
                    color: AppColors.midGray,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'أعلى يوم: ${day(best?['date'])} | ${written(most)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }
}

/// How much of the month's target was sold.
class TargetBar extends StatelessWidget {
  const TargetBar({
    super.key,
    required this.sales,
    required this.target,
    required this.currency,
    this.dark = false,
  });

  final num sales;
  final num target;
  final String currency;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final percent = (sales / target * 100).round();
    final ink = dark ? AppColors.white : AppColors.black;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: (sales / target).clamp(0, 1).toDouble(),
            minHeight: 8,
            color: dark ? AppColors.white : AppColors.accent,
            backgroundColor: dark ? Colors.white24 : AppColors.lightGray,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '$percent% من المستهدف (${formatMoney(target, 0)} $currency)',
          style: TextStyle(
            color: ink.withValues(alpha: 0.8),
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Debts as the manager reads them: how much, and how late.
List<RankRow> debtorRows(
  TeamData data,
  void Function(Map<String, dynamic> row) onTap,
) => [
  for (final row in data.rows('debtors'))
    RankRow(
      label: '${row['label'] ?? row['name']}',
      value: formatMoney(row['amount'] as num, 0),
      amount: row['amount'] as num,
      note: (row['overdue'] as num? ?? 0) > 0
          ? 'متأخر: ${formatMoney(row['overdue'] as num, 0)}'
                '${row['days'] == null ? '' : ' | منذ ${row['days']} يوم'}'
          : 'لا توجد متأخرات',
      warn: (row['overdue'] as num? ?? 0) > 0,
      onTap: () => onTap(row),
    ),
];

List<RankRow> buyerRows(
  TeamData data,
  void Function(Map<String, dynamic> row) onTap,
) => [
  for (final row in data.rows('buyers'))
    RankRow(
      label: '${row['label'] ?? row['name']}',
      value: formatMoney(row['amount'] as num, 0),
      amount: row['amount'] as num,
      note: 'عدد الفواتير: ${row['invoices']}',
      onTap: () => onTap(row),
    ),
];

List<RankRow> itemRows(TeamData data) => [
  for (final row in data.rows('items'))
    RankRow(
      label: '${row['label'] ?? row['code']}',
      value: formatMoney(row['amount'] as num, 0),
      amount: row['amount'] as num,
      note: 'الكمية: ${plainNumber(row['qty'])} ${row['uom'] ?? ''}',
    ),
];

String plainNumber(Object? value) {
  final number = value as num? ?? 0;
  return number == number.roundToDouble()
      ? formatMoney(number, 0)
      : formatMoney(number, 2);
}

/// The month being looked at, and the way to the ones before.
class MonthBar extends StatelessWidget {
  const MonthBar({super.key, required this.month, required this.onChanged});

  final DateTime month;
  final ValueChanged<DateTime> onChanged;

  static const _names = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  static String name(DateTime month) =>
      '${_names[month.month - 1]} ${month.year}';

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final last = month.year == now.year && month.month == now.month;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.field),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'الشهر السابق',
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: () => onChanged(DateTime(month.year, month.month - 1)),
          ),
          Expanded(
            child: Text(
              name(month),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            tooltip: 'الشهر التالي',
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: last
                ? null
                : () => onChanged(DateTime(month.year, month.month + 1)),
          ),
        ],
      ),
    );
  }
}
