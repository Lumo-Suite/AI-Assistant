import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import 'actions.dart';
import 'agenda.dart';
import 'hk_traffic.dart';
import 'itinerary.dart';
import 'knowledge.dart';
import 'office_calendar.dart';
import 'travel_weather.dart';

class Commute {
  Commute(
    this.destination,
    this.arrival,
    this.minutes,
    this.buffer,
    this.days, {
    this.road,
    this.usual,
  }) {
    if ((road == null) != (usual == null) ||
        road != null &&
            (!trafficRoutes.containsKey(road) ||
                usual! < 1 ||
                usual! > minutes)) {
      throw const FormatException('路段平时耗时应在 1 分钟与全程时长之间');
    }
    if (destination.trim().isEmpty ||
        destination.length > 160 ||
        arrival < 0 ||
        arrival >= 1440 ||
        minutes < 1 ||
        minutes > 360 ||
        buffer < 0 ||
        buffer > 180 ||
        days.isEmpty ||
        days.any((d) => d < 1 || d > 7)) {
      throw const FormatException('请核对目的地、时间和通勤日');
    }
  }
  final String destination;
  final int arrival, minutes, buffer;
  final Set<int> days;
  final (String, String)? road;
  final int? usual;

  ({DateTime leave, int extra})? adjustment(
    City city,
    DateTime now,
    Iterable<RoadTime> times,
  ) {
    if (road == null || city.zone != 'Asia/Hong_Kong') return null;
    final selected = times
        .where((r) => r.route == trafficRoutes[road] && r.fresh(now))
        .singleOrNull;
    if (selected == null || selected.minutes <= usual!) return null;
    final normal = next(city, now).leave;
    if (!normal.isAfter(now) ||
        normal.difference(now) > const Duration(hours: 1)) {
      return null;
    }
    final extra = selected.minutes - usual!;
    return (
      leave: cityTime(city, normal.subtract(Duration(minutes: extra))),
      extra: extra,
    );
  }

  ({DateTime leave, DateTime arrive}) next(City city, DateTime now) {
    final today = cityTime(city, now);
    for (var i = 0; i <= 7; i++) {
      final d = DateTime.utc(
        today.year,
        today.month,
        today.day + i,
        arrival ~/ 60,
        arrival % 60,
      );
      if (!days.contains(d.weekday)) continue;
      final utc = instant(localStamp(d), city.zone);
      if (!utc.isAfter(now)) continue;
      return (
        leave: cityTime(
          city,
          utc.subtract(Duration(minutes: minutes + buffer)),
        ),
        arrive: cityTime(city, utc),
      );
    }
    throw const FormatException('请核对通勤日');
  }

  Uri maps(bool apple) => apple
      ? Uri.https('maps.apple.com', '/', {'daddr': destination})
      : Uri.https('www.google.com', '/maps/dir/', {
          'api': '1',
          'destination': destination,
        });
  Json toJson() => {
    'destination': destination,
    'arrival': arrival,
    'minutes': minutes,
    'buffer': buffer,
    'days': days.toList(),
    if (road != null) 'road': [road!.$1, road!.$2, usual],
  };
  factory Commute.from(Json m) => Commute(
    m['destination'],
    m['arrival'],
    m['minutes'],
    m['buffer'],
    Set<int>.from(m['days']),
    road: m['road'] == null
        ? null
        : (m['road'][0] as String, m['road'][1] as String),
    usual: m['road']?[2],
  );
}

DateTime cityTime(City city, DateTime now) {
  if (city.zone == 'UTC') return now.toUtc();
  // Initialize the same zone database used by itinerary imports.
  ensureTravelZones();
  return tz.TZDateTime.from(now, tz.getLocation(city.zone));
}

class Morning {
  Morning(
    this.city, {
    this.commute,
    this.auto = false,
    this.weather = const [],
    this.updated,
  });
  final City city;
  final Commute? commute;
  final bool auto;
  final List<WeatherDay> weather;
  final DateTime? updated;

  bool stale(DateTime now) =>
      updated == null ||
      updated!.isAfter(now) ||
      now.difference(updated!) >= const Duration(hours: 3) ||
      forecast(now) == null;

  WeatherDay? forecast(DateTime now) {
    final date = isoDay(cityTime(city, now));
    return weather.where((w) => w.date == date).firstOrNull;
  }

  Morning withWeather(List<WeatherDay> days, DateTime now) {
    final next = Morning(
      city,
      commute: commute,
      auto: auto,
      weather: days,
      updated: now,
    );
    if (next.forecast(now) == null) throw const FormatException('未获取到当地今日天气');
    return next;
  }

  String summary(DateTime now) {
    final current = cityTime(city, now);
    final w = forecast(now);
    final c = commute;
    final lines = <String>[
      if (w != null) ...[
        '${w.low} 至 ${w.high} °C${w.rain == null ? "" : " · 降水概率 ${w.rain}%"}',
        ...clothing([w]),
        if (updated != null)
          'Open-Meteo · ${localStamp(cityTime(city, updated!))}${stale(now) ? " · 缓存" : ""}',
      ] else
        '暂无今日预报',
    ];
    if (c != null) {
      try {
        final schedule = c.next(city, now);
        String time(DateTime d) =>
            isoDay(current) == isoDay(d) ? clockTime(d) : localStamp(d);
        lines.add('${time(schedule.leave)} 出发 · ${time(schedule.arrive)} 到达');
        lines.add('预计 ${c.minutes} 分钟 · 预留 ${c.buffer} 分钟');
        if (!schedule.leave.isAfter(now)) lines.add('已到计划出发时间');
      } on FormatException {
        lines.add('通勤时间处于夏令时切换，请调整时间');
      }
    }
    return lines.join('\n');
  }

  Memory encode(Memory? old) {
    final body = jsonEncode({
      'city': city,
      'commute': commute,
      'auto': auto,
      'weather': weather,
      'updated': updated?.millisecondsSinceEpoch,
    });
    return old?.change(body: body) ??
        Memory(
          id: 'morning',
          subject: Subject.preference,
          title: '天气和通勤',
          body: body,
          date: day(DateTime.now()),
          allowed: false,
        );
  }

  factory Morning.decode(Memory record) {
    final m = jsonDecode(record.body);
    final city = City.from(m['city']);
    cityTime(city, DateTime.now());
    return Morning(
      city,
      auto: m['auto'],
      commute: m['commute'] == null ? null : Commute.from(m['commute']),
      updated: m['updated'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['updated']),
      weather: [for (final w in m['weather']) WeatherDay.from(w)],
    );
  }
}
