import 'dart:convert';

import 'agenda.dart';
import 'knowledge.dart';
import 'memory_store.dart';

enum CareKind {
  exercise('运动'),
  water('饮水'),
  move('久坐休息'),
  sleep('作息'),
  medicine('用药'),
  visit('复诊'),
  meal('饮食'),
  expense('医疗费用'),
  note('就诊记录');

  const CareKind(this.label);
  final String label;
  bool get scheduled => index <= visit.index;
  bool get supportsMultiple =>
      const {water, move, sleep, medicine}.contains(this);
}

DeviceMemoryStore careStore() => DeviceMemoryStore(name: 'assistant.care.v1');

class Meal {
  Meal(this.grams, this.protein, this.fat, this.carbs) {
    if (![grams, protein, fat, carbs].every((v) => v.isFinite && v >= 0) ||
        grams == 0 ||
        grams > 10000 ||
        protein + fat + carbs > 100.01) {
      throw const FormatException('请核对重量和每百克营养值');
    }
  }
  final double grams, protein, fat, carbs;
  double get calories => (4 * protein + 9 * fat + 4 * carbs) * grams / 100;
  String get summary =>
      '${grams.toStringAsFixed(1)} g · 估算 ${calories.toStringAsFixed(1)} kcal\n蛋白质 ${(protein * grams / 100).toStringAsFixed(1)} g · 脂肪 ${(fat * grams / 100).toStringAsFixed(1)} g · 碳水 ${(carbs * grams / 100).toStringAsFixed(1)} g';
  List<double> toJson() => [grams, protein, fat, carbs];
  factory Meal.decode(List<dynamic> data) {
    final v = data.map((n) => (n as num).toDouble()).toList();
    return Meal(v[0], v[1], v[2], v[3]);
  }
}

class ExerciseWeek {
  ExerciseWeek(this.minutes, Iterable<int> days)
    : weekdays = List.unmodifiable(days.toSet().toList()..sort()) {
    if (weekdays.isEmpty ||
        weekdays.any((d) => d < 1 || d > 7) ||
        minutes < weekdays.length ||
        minutes > weekdays.length * 1440) {
      throw const FormatException('请选择训练日，核对每周总分钟数');
    }
  }
  final int minutes;
  final List<int> weekdays;
  int duration(int weekday) {
    final i = weekdays.indexOf(weekday);
    if (i < 0) return 0;
    return minutes ~/ weekdays.length + (i < minutes % weekdays.length ? 1 : 0);
  }

  DateTime onOrAfter(DateTime from, DateTime time) {
    for (var i = 0; i < 7; i++) {
      final date = DateTime(
        from.year,
        from.month,
        from.day + i,
        time.hour,
        time.minute,
      );
      if (weekdays.contains(date.weekday)) return date;
    }
    throw const FormatException('无有效训练日');
  }

  Map<String, dynamic> toJson() => {'minutes': minutes, 'weekdays': weekdays};
  factory ExerciseWeek.decode(Map<String, dynamic> data) =>
      ExerciseWeek(data['minutes'], List<int>.from(data['weekdays']));
  String get summary =>
      [for (final d in weekdays) '周${"一二三四五六日"[d - 1]} ${duration(d)} 分钟']
          .join(' · ');
}

class Care {
  Care(
    this.kind,
    this.title,
    this.owner,
    this.start, {
    this.interval = 0,
    this.paused = false,
    this.times = const [],
    this.meal,
    this.cents,
    this.original,
    this.week,
    Iterable<int> additionalMinutes = const [],
  }) : additionalMinutes = List.unmodifiable(
         additionalMinutes.toList()..sort(),
       ) {
    if (this.additionalMinutes.isNotEmpty &&
        (!kind.supportsMultiple ||
            interval != 1 ||
            this.additionalMinutes.length > 11 ||
            this.additionalMinutes.first <= start.hour * 60 + start.minute ||
            this.additionalMinutes.last >= 1440 ||
            this.additionalMinutes.toSet().length !=
                this.additionalMinutes.length)) {
      throw const FormatException('每天最多 12 个不同的时刻，附加时刻需晚于首次提醒');
    }
    if (owner.trim().isEmpty ||
        title.trim().isEmpty ||
        ![0, 1, 7, 14, 28].contains(interval) ||
        week != null && (kind != CareKind.exercise || interval != 0) ||
        (kind == CareKind.meal) != (meal != null) ||
        (kind == CareKind.expense) != (cents != null) ||
        cents != null && cents! <= 0 ||
        !kind.scheduled && (interval != 0 || paused || times.isNotEmpty)) {
      throw const FormatException('请核对成员、内容、金额和计划周期');
    }
  }
  final CareKind kind;
  final String owner, title;
  final DateTime start;
  final int interval;
  final bool paused;
  final List<DateTime> times;
  final Meal? meal;
  final int? cents;
  final Memory? original;
  final ExerciseWeek? week;
  final List<int> additionalMinutes;
  List<int> get dailyMinutes => [
    start.hour * 60 + start.minute,
    ...additionalMinutes,
  ];
  DateTime? get next {
    if (!kind.scheduled) return null;
    if (week != null) {
      final last = times.lastOrNull;
      final from = last == null
          ? start
          : DateTime(last.year, last.month, last.day + 1);
      return week!.onOrAfter(from, start);
    }
    if (times.isEmpty) return start;
    if (interval == 0) return null;
    final last = times.last;
    if (additionalMinutes.isNotEmpty) {
      for (final minute in dailyMinutes) {
        if (minute > last.hour * 60 + last.minute) {
          return DateTime(
            last.year,
            last.month,
            last.day,
            minute ~/ 60,
            minute % 60,
          );
        }
      }
    }
    int ordinal(DateTime d) =>
        DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
    final cycles = (ordinal(last) - ordinal(start)) ~/ interval + 1;
    return DateTime(
      start.year,
      start.month,
      start.day + interval * cycles,
      start.hour,
      start.minute,
    );
  }

  bool due(DateTime now) => !paused && next != null && !next!.isAfter(now);
  Care complete(DateTime now, {DateTime? actual}) {
    final at = actual ?? now;
    if (at.isAfter(now)) throw const FormatException('完成时间不能晚于现在');
    if (!due(at)) throw const FormatException('所选时间没有到期事项');
    return change(times: [...times, at]);
  }

  Care change({List<DateTime>? times, bool? paused}) => Care(
    kind,
    title,
    owner,
    start,
    interval: interval,
    paused: paused ?? this.paused,
    times: times ?? this.times,
    original: original,
    meal: meal,
    cents: cents,
    week: week,
    additionalMinutes: additionalMinutes,
  );
  Memory record() {
    final body = jsonEncode({
      'kind': kind.name,
      'owner': owner,
      'start': start.toIso8601String(),
      'interval': interval,
      'paused': paused,
      'times': times.map((t) => t.toIso8601String()).toList(),
      if (meal != null) 'meal': meal,
      if (cents != null) 'cents': cents,
      if (week != null) 'week': week,
      if (additionalMinutes.isNotEmpty) 'additionalMinutes': additionalMinutes,
    });
    return Memory(
      id: original?.id,
      created: original?.created,
      title: title,
      body: body,
      date: day(start),
      subject: Subject.habit,
      allowed: false,
    );
  }

  factory Care.decode(Memory row) {
    final m = jsonDecode(row.body);
    return Care(
      CareKind.values.byName(m['kind']),
      row.title,
      m['owner'],
      DateTime.parse(m['start']),
      interval: m['interval'],
      paused: m['paused'],
      times: [for (final v in m['times']) DateTime.parse(v)],
      meal: m['meal'] == null ? null : Meal.decode(m['meal']),
      cents: m['cents'],
      original: row,
      week: m['week'] == null ? null : ExerciseWeek.decode(m['week']),
      additionalMinutes: List<int>.from(m['additionalMinutes'] ?? const []),
    );
  }
}
