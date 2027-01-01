import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';
import 'companies.dart';
import 'money.dart';

/// The manager's team for a month; see
/// erpnext/red_app_patch/mobile_team_details.py. The server alone decides who
/// is in it. What a field does not say is null, never zero.
class TeamData {
  TeamData(this.json, {this.savedAt});

  final Map<String, dynamic> json;

  /// Set when the server could not be reached and this is the saved copy.
  final DateTime? savedAt;

  late final List<Map<String, dynamic>> reps = rows('reps');

  List<Map<String, dynamic>> rows(String key) => [
    for (final row in json[key] as List? ?? const [])
      Map<String, dynamic>.from(row as Map),
  ];

  /// Over all the reps; null unless known for each.
  num? total(String key) => reps.any((r) => r[key] is! num)
      ? null
      : reps.fold<num>(0, (sum, r) => sum + (r[key] as num));

  /// Over the reps that have one.
  num? totalOfKnown(String key) => reps.every((r) => r[key] is! num)
      ? null
      : reps.fold<num>(0, (sum, r) => sum + (r[key] as num? ?? 0));

  String get currency => currencyLabel(json['currency'] as String?);

  static String _month(DateTime month) =>
      '${month.year}-${'${month.month}'.padLeft(2, '0')}-01';

  static Future<String> _key(String rest) async =>
      Companies.key('${await AuthService.currentUserId()}|$rest');

  static Future<TeamData> load(DateTime month) async {
    final params = {'month': _month(month)};
    final result = await CacheService.getListCached(
      cacheDoctype: 'TeamOverview',
      cacheKey: await _key(_month(month)),
      fetch: () async {
        try {
          return [
            await ErpService.callMethod(
              '/api/method/red_app.mobile_team_details.overview',
              params: params,
            ),
          ];
        } on ErpException catch (e) {
          if (!e.serverRejected || e.sessionExpired) rethrow;
          // A server older than this, or a refusal: it says so again here.
          return [
            await ErpService.callMethod(
              '/api/method/red_app.mobile_team.dashboard',
              params: params,
            ),
          ];
        }
      },
    );
    return TeamData(
      result.rows.single,
      savedAt: result.fromCache ? result.cachedAt : null,
    );
  }

  /// One rep in detail.
  static Future<TeamData> member(String rep, DateTime month) async {
    final result = await CacheService.getListCached(
      cacheDoctype: 'TeamMember',
      cacheKey: await _key('$rep|${_month(month)}'),
      fetch: () async => [
        await ErpService.callMethod(
          '/api/method/red_app.mobile_team_details.member',
          params: {'sales_person': rep, 'month': _month(month)},
        ),
      ],
    );
    return TeamData(
      result.rows.single,
      savedAt: result.fromCache ? result.cachedAt : null,
    );
  }
}

String currencyLabel(String? code) =>
    code == null || code.isEmpty || code == 'EGP' ? 'ج.م' : code;

/// How far [now] is from [before], in percent; null with nothing to compare.
int? changeOf(num? now, num? before) => now == null || before == null
    ? null
    : before <= 0
    ? null
    : ((now - before) / before * 100).round();

/// What in a rep's month asks for the manager's attention, the worst first.
/// [now] is the time the server answered; a finished month has no today.
List<String> attention(
  Map<String, dynamic> rep,
  DateTime month,
  DateTime now,
  String currency,
) {
  final current = month.year == now.year && month.month == now.month;
  final target = rep['target'] as num?;
  final sales = rep['achieved'] as num? ?? 0;
  final part = now.day / DateTime(now.year, now.month + 1, 0).day;
  final overdue = rep['overdue'] as num?;
  final last = DateTime.tryParse('${(rep['last_visit'] as Map?)?['at']}');
  // By the calendar: yesterday evening is a day ago, this morning too.
  final idle = last == null
      ? null
      : DateTime.utc(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime.utc(last.year, last.month, last.day)).inDays;
  return [
    if (current && idle != null && idle >= 2)
      'لم يسجّل زيارات منذ $idle ${idle > 10 ? 'يومًا' : 'أيام'}'
    else if (current && rep['visits_today'] == 0 && now.hour >= 12)
      'لم يسجّل أي زيارة اليوم',
    if (current && target != null && target > 0 && sales < target * part * 0.7)
      'المبيعات أقل من المعدل المطلوب لتحقيق المستهدف',
    if (overdue != null && overdue > 0)
      'مستحقات متأخرة: ${formatMoney(overdue, 0)} $currency',
  ];
}
