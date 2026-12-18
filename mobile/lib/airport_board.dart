import 'dart:convert';

import 'package:http/http.dart' as http;

import 'source_reader.dart';

String hkDate(DateTime instant) => instant
    .toUtc()
    .add(const Duration(hours: 8))
    .toIso8601String()
    .substring(0, 10);

String? normalizedFlight(String raw) {
  final m = RegExp(r'^([A-Z0-9]{2})\s*0*(\d{1,4}[A-Z]?)$')
      .firstMatch(raw.trim().toUpperCase());
  if (m == null || RegExp(r'^\d\d$').hasMatch(m[1]!)) return null;
  return '${m[1]}${m[2]}';
}

class HongKongFlight {
  HongKongFlight(String number, this.arrival, String airport, this.date)
    : number =
          normalizedFlight(number) ?? (throw const FormatException('请核对航班号')),
      airport = airport.trim().toUpperCase() {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(this.airport) ||
        this.airport == 'HKG') {
      throw const FormatException('请填写对端机场三字代码');
    }
    if (DateTime.tryParse(date)?.toIso8601String().split('T').first != date) {
      throw const FormatException('香港当地日期无效');
    }
  }
  final String number, airport, date;
  final bool arrival;
  String get label =>
      '$number · ${arrival ? "$airport → HKG" : "HKG → $airport"} · $date';
  String get direction => arrival ? '抵港' : '离港';
  Uri get page => Uri.https(
    'www.hongkongairport.com',
    '/en/flights/${arrival ? "arrivals" : "departures"}/passenger.page',
  );
  Uri get feed =>
      Uri.https('www.hongkongairport.com', '/flightinfo-rest/rest/flights', {
        'date': date,
        'arrival': arrival.toString(),
        'lang': 'en',
        'cargo': 'false',
      });
  int daysAway(DateTime now) =>
      DateTime.parse('${date}T00:00Z')
          .difference(DateTime.parse('${hkDate(now)}T00:00Z'))
          .inDays;
  bool active(DateTime now) => daysAway(now).abs() <= 1;
  Map<String, dynamic> toJson() => {
    'number': number,
    'arrival': arrival,
    'airport': airport,
    'date': date,
  };
  factory HongKongFlight.from(Map data) => HongKongFlight(
    data['number'],
    data['arrival'],
    data['airport'],
    data['date'],
  );

  Future<FlightReport> read(http.Client client) async {
    final result = await publicDocument(client, feed);
    final rows = jsonDecode(result.text);
    if (rows is! List) throw const FormatException('机场数据无效');
    final matches = <FlightReport>[];
    for (final board in rows) {
      if (board['date'] != date ||
          board['arrival'] != arrival ||
          board['cargo'] != false) {
        continue;
      }
      final updated = DateTime.tryParse(board['lastUpdatedTime'] ?? '');
      if (updated == null || !updated.isUtc) {
        throw const FormatException('机场更新时间无效');
      }
      for (final row in board['list'] as List) {
        final endpoints = row[arrival ? 'origin' : 'destination'];
        if (endpoints is! List || !endpoints.contains(airport)) continue;
        final numbers = row['flight'];
        if (numbers is! List ||
            !numbers.any((f) => normalizedFlight(f['no'] ?? '') == number)) {
          continue;
        }
        final time = row['time'];
        if (time is! String ||
            !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
          throw const FormatException('航班时间无效');
        }
        String field(String key) {
          final text = (row[key] as String? ?? '').trim();
          if (text.length > 100) throw const FormatException('航班字段无效');
          return text;
        }

        matches.add(
          FlightReport(
            updated,
            time,
            field('status'),
            field('terminal'),
            field('gate'),
            field('baggage'),
            field('aisle'),
          ),
        );
      }
    }
    if (matches.isEmpty) throw const FormatException('机场暂未发布匹配航班');
    if (matches.length > 1) throw const FormatException('存在多个匹配航班，请向机场核实');
    return matches.single;
  }
}

class FlightReport {
  FlightReport(
    this.updated,
    this.time,
    this.status,
    this.terminal,
    this.gate,
    this.baggage,
    this.aisle,
  );
  final DateTime updated;
  final String time, status, terminal, gate, baggage, aisle;
  bool get cancelled =>
      RegExp(r'\bcancel(?:l)?ed\b', caseSensitive: false).hasMatch(status);
  String get published => updated
      .toUtc()
      .add(const Duration(hours: 8))
      .toIso8601String()
      .substring(0, 16)
      .replaceFirst('T', ' ');
  Map<String, dynamic> toJson() => {
    'updated': updated.toIso8601String(),
    'time': time,
    'status': status,
    'terminal': terminal,
    'gate': gate,
    'baggage': baggage,
    'aisle': aisle,
  };
  factory FlightReport.from(Map data) => FlightReport(
    DateTime.parse(data['updated']),
    data['time'],
    data['status'],
    data['terminal'],
    data['gate'],
    data['baggage'],
    data['aisle'],
  );
  String get key => jsonEncode(toJson()..remove('updated'));

  int? delay(String date) {
    final m = RegExp(
      r'^Est at ((?:[01]\d|2[0-3]):[0-5]\d)(?: \((\d\d)/(\d\d)/(\d{4})\))?$',
    ).firstMatch(status);
    if (m == null) return null;
    final estimatedDay = m[2] == null ? date : '${m[4]}-${m[3]}-${m[2]}';
    final estimated = DateTime.tryParse('${estimatedDay}T${m[1]}Z');
    if (estimated == null ||
        !estimated.toIso8601String().startsWith(estimatedDay)) {
      return null;
    }
    return estimated.difference(DateTime.parse('${date}T${time}Z')).inMinutes;
  }

  String headline(String date) {
    if (cancelled) return '航班取消';
    final minutes = delay(date);
    if (minutes != null && minutes > 0) return '预计延误 $minutes 分钟 · $status';
    return switch (status) {
      '' => '计划 $time',
      'Boarding' => '正在登机',
      'Final Call' => '最后召集',
      'Gate Closed' => '登机口关闭',
      _ => status,
    };
  }

  String details(FlightReport? before) {
    final parts = <String>['计划 $time'];
    void add(String label, String value, String? old) {
      if (old != null && old.isNotEmpty && old != value) {
        parts.add('$label $old → ${value.isEmpty ? "待公布" : value}');
      } else if (value.isNotEmpty) {
        parts.add('$label $value');
      }
    }

    add('航站楼', terminal, before?.terminal);
    add('登机口', gate, before?.gate);
    add('值机区', aisle, before?.aisle);
    add('行李转盘', baggage, before?.baggage);
    return parts.join(' · ');
  }
}
