/// When the user wants to be reminded of a due invoice: how many days
/// before it, and at what time of the day. One choice for all invoices.
class DueReminders {
  const DueReminders({
    this.auto = false,
    this.days = const [2, 0],
    this.hour = 9,
    this.minute = 0,
  });

  /// The days offered, 0 being the due date itself.
  static const choices = [0, 1, 2, 3, 5, 7, 10, 14, 30];

  /// Whether every due invoice goes into the calendar by itself.
  final bool auto;

  /// Never empty, the furthest first.
  final List<int> days;
  final int hour, minute;

  DueReminders copyWith({
    bool? auto,
    List<int>? days,
    int? hour,
    int? minute,
  }) => DueReminders(
    auto: auto ?? this.auto,
    days: days ?? this.days,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
  );

  factory DueReminders.fromJson(Map<String, dynamic> json) {
    const usual = DueReminders();
    final saved = json['days'];
    final days = saved is List
        ? (saved.whereType<int>().where((d) => d >= 0).toSet().toList()
            ..sort((a, b) => b - a))
        : const <int>[];
    final hour = json['hour'], minute = json['minute'];
    return DueReminders(
      auto: json['on'] == true,
      days: days.isEmpty ? usual.days : days,
      hour: hour is int && hour >= 0 && hour < 24 ? hour : usual.hour,
      minute: minute is int && minute >= 0 && minute < 60
          ? minute
          : usual.minute,
    );
  }

  Map<String, dynamic> toJson() => {
    'on': auto,
    'days': days,
    'hour': hour,
    'minute': minute,
  };

  /// What an event in the calendar depends on.
  String get signature => '${days.join(',')}@$hour:$minute';

  /// 9:00 صباحًا
  String get timeLabel => clockLabel(hour, minute);

  String get label => '${days.map(dayLabel).join('، ')} — $timeLabel';

  static String dayLabel(int days) => switch (days) {
    0 => 'يوم الاستحقاق',
    1 => 'قبله بيوم',
    2 => 'قبله بيومين',
    7 => 'قبله بأسبوع',
    14 => 'قبله بأسبوعين',
    30 => 'قبله بشهر',
    <= 10 => 'قبله بـ$days أيام',
    _ => 'قبله بـ$days يومًا',
  };
}

String clockLabel(int hour, int minute) {
  final twelve = hour % 12 == 0 ? 12 : hour % 12;
  final minutes = minute.toString().padLeft(2, '0');
  return '$twelve:$minutes ${hour < 12 ? 'صباحًا' : 'مساءً'}';
}
