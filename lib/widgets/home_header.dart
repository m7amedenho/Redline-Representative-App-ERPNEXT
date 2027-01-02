import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../screens/treasury_screen.dart' show TreasuryInfo;
import '../theme/app_theme.dart';
import '../utils/home_trend.dart';
import '../utils/money.dart';
import 'home_icon.dart';
import 'server_status_icon.dart';
import 'trend_chart.dart';

/// The colours of the top of the home screen, all taken from the company's.
class HeaderColors {
  HeaderColors._(this.base, this.glow, this.ink);

  factory HeaderColors.of(Color accent) {
    final dark = AppColors.on(accent) == AppColors.white;
    return dark
        ? HeaderColors._(
            Color.lerp(accent, AppColors.black, 0.72)!,
            Color.lerp(accent, AppColors.black, 0.38)!,
            AppColors.white,
          )
        // A pale company colour keeps its light, and what is on it is dark.
        : HeaderColors._(
            Color.lerp(accent, AppColors.white, 0.35)!,
            accent,
            AppColors.black,
          );
  }

  final Color base, glow, ink;

  bool get isDark => ink == AppColors.white;
  Color get soft => ink.withValues(alpha: 0.78);
  Color get glass => ink.withValues(alpha: 0.10);
  Color get rim => ink.withValues(alpha: 0.28);
  Color get up => isDark ? const Color(0xFF8BE3A8) : AppColors.success;
  Color get down => isDark ? const Color(0xFFFFB3AE) : AppColors.danger;
}

/// A round glass button of the header, with a count when there is one.
class HeaderButton extends StatelessWidget {
  const HeaderButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.count = 0,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int count;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final colors = HeaderColors.of(AppColors.accent);
    return Semantics(
      label: label,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 44,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: colors.glass,
              shape: CircleBorder(side: BorderSide(color: colors.rim)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Center(
                  child: Icon(icon, size: 23, color: iconColor ?? colors.ink),
                ),
              ),
            ),
            if (count > 0)
              PositionedDirectional(
                top: -3,
                end: -3,
                child: IgnorePointer(
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 20,
                      minHeight: 20,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.ink,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      textScaler: TextScaler.noScaling,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: colors.base,
                        fontSize: 11,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The top of the home screen: who is signed in, the money in the treasury,
/// how the work is going, and the two things done most.
class HomeHeader extends StatelessWidget {
  const HomeHeader({
    super.key,
    required this.name,
    this.photo,
    required this.now,
    required this.unread,
    required this.incoming,
    required this.onIncoming,
    required this.treasuries,
    required this.balances,
    required this.loadingTreasuries,
    required this.trend,
    required this.loadingTrend,
    required this.look,
    required this.onLook,
    required this.onAccount,
    required this.onNotifications,
    required this.onTreasury,
    required this.onInvoice,
    required this.onExpense,
  });

  /// Empty until known.
  final String name;
  final Uint8List? photo;
  final DateTime now;
  final int unread;

  /// Shipments on their way to the user.
  final int incoming;
  final VoidCallback onIncoming;
  final List<TreasuryInfo> treasuries;
  final Map<String, num> balances;
  final bool loadingTreasuries;
  final HomeTrend? trend;
  final bool loadingTrend;

  /// Null until read from the phone: nothing is shown that should be hidden.
  final HomeLook? look;
  final ValueChanged<HomeLook> onLook;
  final VoidCallback onAccount, onNotifications, onInvoice, onExpense;
  final ValueChanged<TreasuryInfo> onTreasury;

  static const _months = [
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

  @override
  Widget build(BuildContext context) {
    final colors = HeaderColors.of(AppColors.accent);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(36)),
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.base),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(1, 1.1),
              radius: 1.1,
              colors: [colors.glow, colors.glow.withValues(alpha: 0)],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.9, -0.7),
                radius: 0.9,
                colors: [
                  colors.glow.withValues(alpha: 0.6),
                  colors.glow.withValues(alpha: 0),
                ],
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 14,
                20,
                22,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _who(colors),
                  const SizedBox(height: 18),
                  _card(context, colors),
                  const SizedBox(height: 12),
                  _buttons(colors),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _who(HeaderColors colors) => Row(
    children: [
      Semantics(
        label: 'الحساب',
        button: true,
        excludeSemantics: true,
        onTap: onAccount,
        child: Material(
          color: colors.ink,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onAccount,
            child: SizedBox.square(
              dimension: 52,
              child: Center(
                child: photo != null
                    ? Ink.image(image: MemoryImage(photo!), fit: BoxFit.cover)
                    : name.isEmpty
                    ? Icon(Icons.person_rounded, color: colors.base, size: 28)
                    : Text(
                        name.characters.first,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: colors.base,
                          fontSize: 23,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              now.hour >= 4 && now.hour < 12 ? 'صباح الخير' : 'مساء الخير',
              style: TextStyle(color: colors.soft, fontSize: 12.5, height: 1.4),
            ),
            if (name.isNotEmpty)
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 18,
                  height: 1.4,
                  fontWeight: FontWeight.w800,
                ),
              ),
            Text(
              '${now.day} ${_months[now.month - 1]} ${now.year}',
              style: TextStyle(color: colors.soft, fontSize: 11.5, height: 1.4),
            ),
          ],
        ),
      ),
      const SizedBox(width: 6),
      HeaderButton(
        icon: Icons.local_shipping_outlined,
        label: incoming > 0
            ? 'شحنات في الطريق إليك: $incoming'
            : 'لا توجد شحنات في الطريق إليك',
        count: incoming,
        onTap: onIncoming,
      ),
      const SizedBox(width: 6),
      const ServerStatusIcon(),
      const SizedBox(width: 6),
      HeaderButton(
        icon: Icons.notifications_none_rounded,
        label: unread > 0 ? 'الإشعارات، $unread غير مقروءة' : 'الإشعارات',
        count: unread,
        onTap: onNotifications,
      ),
    ],
  );

  Widget _card(BuildContext context, HeaderColors colors) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    return Container(
      height: 128 * (0.45 + 0.55 * scale),
      decoration: BoxDecoration(
        color: colors.glass,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.rim),
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 11,
              child: _Treasuries(header: this, colors: colors),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: SizedBox(width: 1, child: ColoredBox(color: colors.rim)),
            ),
            Expanded(flex: 9, child: _trend(context, colors)),
          ],
        ),
      ),
    );
  }

  Widget _trend(BuildContext context, HeaderColors colors) {
    final look = this.look, trend = this.trend;
    if (look == null || trend == null) {
      return Center(
        child: loadingTrend || look == null
            ? SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.soft,
                ),
              )
            : Text(
                'لا توجد بيانات بعد',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.soft, fontSize: 11.5),
              ),
      );
    }
    final total = trend.total(look.metric, look.period);
    final money = look.metric != TrendMetric.visits;
    final hidden = money && look.hidden;
    final old = DateUtils.dateOnly(now).isAfter(trend.last);
    final period = old
        ? 'حتى ${trend.last.day} ${_months[trend.last.month - 1]}'
        : look.period.label;
    void open() => showTrendOptions(context, look: look, onChanged: onLook);
    return Semantics(
      button: true,
      excludeSemantics: true,
      onTap: open,
      label:
          '${look.metric.label} $period'
          '${hidden ? '' : '، ${formatMoney(total, 0)}'}، اضغط لتغيير المؤشر',
      child: InkWell(
        onTap: open,
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      look.metric.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.soft, fontSize: 12),
                    ),
                  ),
                  Icon(Icons.tune_rounded, size: 16, color: colors.soft),
                ],
              ),
              _Hidden(
                hidden: hidden,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    hidden ? '00,000' : formatMoney(total, 0),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 15,
                      height: 1.4,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: TrendChart(
                  values: trend.values(look.metric, look.period),
                  shape: look.shape,
                  color: colors.ink,
                  mark: AppColors.accent,
                ),
              ),
              Text(
                period,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.soft, fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buttons(HeaderColors colors) {
    Widget button({
      required String label,
      required Widget icon,
      required Color color,
      required Color ink,
      required VoidCallback onTap,
      Color? rim,
    }) => Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: color,
          shape: StadiumBorder(
            side: rim == null ? BorderSide.none : BorderSide(color: rim),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      icon,
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: TextStyle(
                          color: ink,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final accent = AppColors.accent, onAccent = AppColors.on(accent);
    return Row(
      children: [
        button(
          label: 'فاتورة بيع',
          color: colors.isDark ? AppColors.white : AppColors.black,
          ink: colors.isDark ? AppColors.black : AppColors.white,
          onTap: onInvoice,
          icon: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(11),
            ),
            child: HomeIcon(
              'invoice',
              size: 30,
              ink: onAccent,
              paper: accent,
              behind: accent,
            ),
          ),
        ),
        const SizedBox(width: 12),
        button(
          label: 'تسجيل مصروف',
          color: colors.glass,
          rim: colors.rim,
          ink: colors.ink,
          onTap: onExpense,
          icon: HomeIcon(
            'expense',
            size: 32,
            ink: colors.ink,
            paper: colors.base,
            behind: colors.base,
          ),
        ),
      ],
    );
  }
}

/// The money held, one treasury at a time. Swiping shows the others.
class _Treasuries extends StatefulWidget {
  const _Treasuries({required this.header, required this.colors});

  final HomeHeader header;
  final HeaderColors colors;

  @override
  State<_Treasuries> createState() => _TreasuriesState();
}

class _TreasuriesState extends State<_Treasuries> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final header = widget.header, colors = widget.colors;
    final list = header.treasuries;
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: header.loadingTreasuries
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.soft,
                  ),
                )
              : Text(
                  'لا توجد خزائن مرتبطة بحسابك حاليًا',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.soft, fontSize: 12),
                ),
        ),
      );
    }
    final page = _page.clamp(0, list.length - 1);
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: list.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (_, i) => _one(list[i], colors, header),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _change(header, colors),
                ),
              ),
              if (list.length > 1) ...[
                const SizedBox(width: 6),
                Semantics(
                  label: 'الخزنة ${page + 1} من ${list.length}',
                  excludeSemantics: true,
                  // More dots than these would not fit.
                  child: list.length > 6
                      ? Text(
                          '${page + 1} من ${list.length}',
                          style: TextStyle(
                            color: colors.ink,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : Row(
                          children: [
                            for (var i = 0; i < list.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                margin: const EdgeInsetsDirectional.only(
                                  start: 3,
                                ),
                                width: i == page ? 10 : 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: i == page ? colors.ink : colors.rim,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _one(TreasuryInfo treasury, HeaderColors colors, HomeHeader header) {
    final look = header.look;
    final hidden = look?.hidden ?? true;
    final balance = header.balances[treasury.name];
    final code = treasury.currency;
    final currency = code == null || code == 'EGP' ? 'ج.م' : code;
    return InkWell(
      onTap: () => header.onTreasury(treasury),
      borderRadius: const BorderRadius.only(topRight: Radius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 14, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              treasury.treasuryName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.soft, fontSize: 12),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      label: hidden ? 'الرصيد مخفي' : null,
                      excludeSemantics: hidden,
                      child: _Hidden(
                        hidden: hidden,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                // Not the amount itself: its length would tell.
                                hidden
                                    ? '00,000'
                                    : balance == null
                                    ? '-'
                                    : formatMoney(balance, 0),
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  color: colors.ink,
                                  fontSize: 28,
                                  height: 1.2,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                currency,
                                style: TextStyle(
                                  color: colors.ink,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: look == null
                        ? null
                        : () => header.onLook(look.copyWith(hidden: !hidden)),
                    tooltip: hidden ? 'إظهار الرصيد' : 'إخفاء الرصيد',
                    style: IconButton.styleFrom(
                      backgroundColor: colors.glass,
                      foregroundColor: colors.ink,
                      disabledForegroundColor: colors.soft,
                      fixedSize: const Size.square(40),
                      minimumSize: const Size.square(40),
                      padding: EdgeInsets.zero,
                    ),
                    icon: Icon(
                      hidden
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// How the work goes against the same number of days before.
  Widget _change(HomeHeader header, HeaderColors colors) {
    final look = header.look;
    if (look == null || header.trend == null) return const SizedBox.shrink();
    final change = header.trend!.change(look.metric, look.period);
    final up = (change ?? 0) >= 0;
    final several = header.treasuries.length > 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.glass,
        borderRadius: BorderRadius.circular(20),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          children: [
            if (change != null) ...[
              Icon(
                change == 0
                    ? Icons.remove_rounded
                    : up
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 14,
                color: up ? colors.up : colors.down,
              ),
              const SizedBox(width: 3),
              Text(
                '${change > 0 ? '+' : ''}$change%',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              change == null
                  ? (several ? 'لا مقارنة بعد' : 'لا توجد فترة سابقة للمقارنة')
                  // The dots of the treasuries need room too.
                  : several
                  ? look.metric.label
                  : '${look.metric.label} عن الفترة السابقة',
              style: TextStyle(color: colors.soft, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// Blurs [child] while [hidden].
class _Hidden extends StatelessWidget {
  const _Hidden({required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: hidden ? 9 : 0),
    duration: const Duration(milliseconds: 220),
    builder: (_, blur, child) => ImageFiltered(
      enabled: blur > 0.1,
      imageFilter: ui.ImageFilter.blur(
        sigmaX: blur,
        sigmaY: blur,
        tileMode: TileMode.decal,
      ),
      child: child,
    ),
    child: child,
  );
}
