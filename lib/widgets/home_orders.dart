import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../theme/app_theme.dart';
import '../utils/staff_orders.dart';
import 'home_icon.dart';

/// Orders not seen yet, over everything else on the home screen, as the phone
/// shows its own notices: several lie in one pile, a tap spreads them out, a
/// swipe takes one away as seen, and a tap opens it. Nothing at all is there
/// when there are none.
class HomeOrders extends StatefulWidget {
  const HomeOrders({super.key, required this.onOpen});

  /// Opens the order named; the order's own screen tells that it was seen.
  final ValueChanged<String> onOpen;

  @override
  State<HomeOrders> createState() => _HomeOrdersState();
}

class _HomeOrdersState extends State<HomeOrders> {
  List<Json> _orders = const [];

  /// Swiped away here. One sent again since is another notice.
  final _gone = <String>{};
  bool _open = false;
  late final AppLifecycleListener _resume;

  static String _id(Json order) => '${order['name']}|${order['last_sent']}';

  @override
  void initState() {
    super.initState();
    StaffOrders.changed.addListener(_load);
    _resume = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    StaffOrders.changed.removeListener(_load);
    _resume.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await StaffOrders.load();
      if (!mounted) return;
      _show([
        for (final order in data.waiting)
          if (!_gone.contains(_id(order))) order,
      ]);
    } catch (_) {
      // The rest of the home screen does not depend on it.
    }
  }

  void _show(List<Json> orders) => setState(() {
    _orders = orders;
    if (orders.length < 2) _open = false;
  });

  void _seen(Json order) {
    _gone.add(_id(order));
    _show([
      for (final other in _orders)
        if (!identical(other, order)) other,
    ]);
    // Kept and told later when there is no connection.
    unawaited(StaffOrders.markSeen('${order['name']}'));
  }

  void _spread(bool open) => setState(() => _open = open);

  /// «أمر جديد», «أمران جديدان», «5 أوامر جديدة», «12 أمرًا جديدًا».
  static String _count(int n) => switch (n) {
    1 => 'أمر جديد',
    2 => 'أمران جديدان',
    <= 10 => '$n أوامر جديدة',
    _ => '$n أمرًا جديدًا',
  };

  @override
  Widget build(BuildContext context) {
    if (_orders.isEmpty) return const SizedBox.shrink();
    final top = MediaQuery.paddingOf(context).top + 8;
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _spread(false);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_open)
            Semantics(
              label: 'طي الأوامر',
              button: true,
              child: GestureDetector(
                onTap: () => _spread(false),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 0.82),
                  duration: const Duration(milliseconds: 220),
                  builder: (_, shade, _) => ColoredBox(
                    color: AppColors.black.withValues(alpha: shade),
                  ),
                ),
              ),
            ),
          Positioned(
            top: top,
            left: 12,
            right: 12,
            bottom: _open ? MediaQuery.paddingOf(context).bottom + 4 : null,
            child: _open ? _all() : _pile(),
          ),
        ],
      ),
    );
  }

  Widget _pile() {
    final first = _orders.first, more = _orders.length > 1;
    final behind = math.min(_orders.length - 1, 2);
    return _Falls(
      key: const ValueKey('pile'),
      from: -90,
      child: Padding(
        padding: EdgeInsets.only(bottom: 8.0 * behind),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = behind; i > 0; i--)
              Positioned(
                top: 20,
                bottom: -8.0 * i,
                left: 14.0 * i,
                right: 14.0 * i,
                child: DecoratedBox(
                  decoration: _paper(
                    Color.lerp(AppColors.white, AppColors.black, 0.07 * i)!,
                  ),
                ),
              ),
            _card(
              first,
              foot: more ? '${_count(_orders.length)} - اضغط لعرضها' : null,
              onTap: more
                  ? () => _spread(true)
                  : () => widget.onOpen('${first['name']}'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _all() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 8, bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _count(_orders.length),
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => _spread(false),
              style: TextButton.styleFrom(foregroundColor: AppColors.white),
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              label: const Text('طي'),
            ),
          ],
        ),
      ),
      Flexible(
        child: ListView(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          children: [
            for (final (i, order) in _orders.indexed)
              _Falls(
                key: ValueKey(_id(order)),
                from: -30.0 * math.min(i, 6),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _card(
                    order,
                    onTap: () => widget.onOpen('${order['name']}'),
                  ),
                ),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 2, bottom: 8),
              child: Text(
                'اسحب الأمر جانبًا لإزالته',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  static BoxDecoration _paper(Color color) => BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(22),
    boxShadow: const [
      BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 6)),
    ],
  );

  Widget _card(Json order, {required VoidCallback onTap, String? foot}) {
    final ink = AppColors.accentInk;
    final tile = Color.lerp(AppColors.white, ink, 0.09)!;
    return Semantics(
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'إزالة الأمر'): () => _seen(order),
      },
      child: Dismissible(
        key: ValueKey('swipe ${_id(order)}'),
        onDismissed: (_) => _seen(order),
        child: DecoratedBox(
          decoration: _paper(AppColors.white),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tile,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: HomeIcon('orders', size: 38, behind: tile),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${order['title'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.black,
                              fontSize: 14,
                              height: 1.4,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${order['message'] ?? ''}',
                            maxLines: foot == null ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.black,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                          Text(
                            foot ??
                                'من ${order['sender_name'] ?? ''}، '
                                    '${shortTime(order['last_sent'])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: foot == null ? AppColors.midGray : ink,
                              fontSize: 11.5,
                              height: 1.5,
                              fontWeight: foot == null
                                  ? FontWeight.w400
                                  : FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (foot != null) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.keyboard_arrow_down_rounded, color: ink),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Comes down into its place.
class _Falls extends StatelessWidget {
  const _Falls({super.key, required this.from, required this.child});

  final double from;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 380),
    curve: Curves.easeOutCubic,
    builder: (_, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, from * (1 - t)),
        child: child,
      ),
    ),
    child: child,
  );
}
