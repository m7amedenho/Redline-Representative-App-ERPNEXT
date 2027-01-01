import '../services/auth_service.dart';
import '../services/cache_service.dart';
import 'activity_report.dart';
import 'companies.dart';

/// What the line on the home screen follows.
enum TrendMetric {
  sales('المبيعات'),
  collections('التحصيل'),
  visits('الزيارات');

  const TrendMetric(this.label);
  final String label;
}

enum TrendPeriod {
  week(7, 'آخر 7 أيام'),
  fortnight(14, 'آخر 14 يومًا'),
  month(30, 'آخر 30 يومًا');

  const TrendPeriod(this.days, this.label);
  final int days;
  final String label;
}

enum TrendShape {
  line('خط'),
  bars('أعمدة');

  const TrendShape(this.label);
  final String label;
}

String _day(DateTime date) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).toIso8601String().split('T')[0];

/// The signed-in user's own work, day by day.
class HomeTrend {
  HomeTrend({required this.last, required this.days});

  /// The last day known. Earlier than today when read without a connection.
  final DateTime last;

  /// Day → one amount for each [TrendMetric].
  final Map<String, List<num>> days;

  /// Twice the longest period, so that each can be compared with the one before.
  static final kept = TrendPeriod.values.last.days * 2;

  /// Sales not approved yet are left out, as in the reports.
  factory HomeTrend.of(ActivityData data, DateTime last) {
    final days = <String, List<num>>{};
    void add(Object? date, TrendMetric metric, num amount) {
      final day = '$date'.split(' ').first;
      (days[day] ??= List.filled(TrendMetric.values.length, 0))[metric.index] +=
          amount;
    }

    for (final sale in data.sales) {
      if (sale['pending'] == true) continue;
      add(sale['posting_date'], TrendMetric.sales, sale['amount'] as num? ?? 0);
    }
    for (final receipt in data.collections) {
      add(
        receipt['posting_date'],
        TrendMetric.collections,
        receipt['amount'] as num? ?? 0,
      );
    }
    for (final visit in data.visits) {
      add(visit['visit_datetime'], TrendMetric.visits, 1);
    }
    return HomeTrend(last: last, days: days);
  }

  factory HomeTrend.fromJson(Map<String, dynamic> json) => HomeTrend(
    last: DateTime.parse(json['last'] as String),
    days: {
      for (final day in (json['days'] as Map).entries)
        day.key as String: (day.value as List).cast<num>(),
    },
  );

  Map<String, dynamic> toJson() => {'last': _day(last), 'days': days};

  num _on(TrendMetric metric, int daysAgo) =>
      days[_day(
        DateTime(last.year, last.month, last.day - daysAgo),
      )]?[metric.index] ??
      0;

  /// Oldest first, the last day at the end.
  List<num> values(TrendMetric metric, TrendPeriod period) => [
    for (var i = period.days - 1; i >= 0; i--) _on(metric, i),
  ];

  num total(TrendMetric metric, TrendPeriod period) =>
      values(metric, period).fold<num>(0, (sum, v) => sum + v);

  /// Against the same number of days before, in percent. Null when there was
  /// nothing then to compare with.
  int? change(TrendMetric metric, TrendPeriod period) {
    num before = 0;
    for (var i = period.days; i < period.days * 2; i++) {
      before += _on(metric, i);
    }
    if (before <= 0) return null;
    return ((total(metric, period) - before) / before * 100).round();
  }

  /// [onSaved] gets the copy on the phone first, when there is one.
  static Future<HomeTrend> load({
    required void Function(HomeTrend saved) onSaved,
  }) async {
    final user = await AuthService.currentUserId();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final result = await CacheService.getListStaleWhileRevalidate(
      cacheDoctype: 'HomeTrend',
      cacheKey: Companies.key('$user'),
      onCacheHit: (saved) => onSaved(HomeTrend.fromJson(saved.rows.first)),
      fetch: () async {
        final report = await ActivityApi.report(
          from: _day(DateTime(now.year, now.month, now.day - kept + 1)),
          to: _day(today),
          mine: true,
        );
        return [HomeTrend.of(ActivityData(report), today).toJson()];
      },
    );
    return HomeTrend.fromJson(result.rows.first);
  }
}

/// How the user likes the top of the home screen, kept on this phone.
class HomeLook {
  const HomeLook({
    this.hidden = false,
    this.metric = TrendMetric.sales,
    this.period = TrendPeriod.week,
    this.shape = TrendShape.line,
  });

  /// The money is blurred.
  final bool hidden;
  final TrendMetric metric;
  final TrendPeriod period;
  final TrendShape shape;

  HomeLook copyWith({
    bool? hidden,
    TrendMetric? metric,
    TrendPeriod? period,
    TrendShape? shape,
  }) => HomeLook(
    hidden: hidden ?? this.hidden,
    metric: metric ?? this.metric,
    period: period ?? this.period,
    shape: shape ?? this.shape,
  );

  static Future<HomeLook> load() async {
    try {
      final saved = await CacheService.read(
        'HomeLook',
        '${await AuthService.currentUserId()}',
      );
      final row = saved?.rows.firstOrNull;
      if (row == null) return const HomeLook();
      return HomeLook(
        hidden: row['hidden'] == true,
        metric:
            TrendMetric.values.asNameMap()[row['metric']] ?? TrendMetric.sales,
        period:
            TrendPeriod.values.asNameMap()[row['period']] ?? TrendPeriod.week,
        shape: TrendShape.values.asNameMap()[row['shape']] ?? TrendShape.line,
      );
    } catch (_) {
      return const HomeLook();
    }
  }

  Future<void> save() async {
    try {
      await CacheService.put(
        'HomeLook',
        '${await AuthService.currentUserId()}',
        [
          {
            'hidden': hidden,
            'metric': metric.name,
            'period': period.name,
            'shape': shape.name,
          },
        ],
      );
    } catch (_) {
      // Only the look: asked for again next time.
    }
  }
}
