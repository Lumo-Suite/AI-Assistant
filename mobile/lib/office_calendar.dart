import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'agenda.dart';

const officeChannel = MethodChannel('assistant/office');
bool get officeSupported =>
    !kIsWeb &&
    [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ].contains(defaultTargetPlatform);

String clockTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class CalendarSource {
  CalendarSource(this.id, this.name, this.account);
  final String id, name, account;
}

class OfficeEvent {
  OfficeEvent(
    this.source,
    this.title,
    this.location,
    this.start,
    this.end, {
    this.busy = true,
    this.all = false,
  });
  final CalendarSource source;
  final String title, location;
  final DateTime start, end;
  final bool busy, all;
  bool overlaps(OfficeEvent other) =>
      !identical(this, other) &&
      busy &&
      other.busy &&
      start.isBefore(other.end) &&
      end.isAfter(other.start);
  String period(DateTime date) {
    if (all) return '全天';
    final left = start.isBefore(day(date))
        ? '前日 ${clockTime(start)}'
        : clockTime(start);
    final right = !end.isBefore(day(date, 1))
        ? '次日 ${clockTime(end)}'
        : clockTime(end);
    return '$left 至 $right';
  }
}

typedef TimeGap = ({DateTime start, DateTime end});

List<TimeGap> openings(
  Iterable<OfficeEvent> events,
  DateTime date, {
  int minutes = 30,
}) {
  final start = DateTime(date.year, date.month, date.day, 9);
  final end = DateTime(date.year, date.month, date.day, 18);
  final occupied =
      events
          .where((e) => e.busy && e.start.isBefore(end) && e.end.isAfter(start))
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  final gaps = <TimeGap>[];
  var cursor = start;
  void add(DateTime until) {
    if (until.difference(cursor) >= Duration(minutes: minutes)) {
      gaps.add((start: cursor, end: until));
    }
  }

  for (final e in occupied) {
    add(e.start);
    if (e.end.isAfter(cursor)) cursor = e.end;
  }
  add(end);
  return gaps;
}

Future<List<CalendarSource>> readCalendars({bool request = false}) async {
  if (await officeChannel.invokeMethod<bool>('access', request) != true) {
    throw const FormatException('未获日历读取权限');
  }
  final list = await officeChannel.invokeListMethod<Map>('sources');
  if (list == null) throw const FormatException('未能读取日历');
  return [
    for (final row in list)
      CalendarSource(row['id'], row['name'], row['account']),
  ];
}

Future<List<OfficeEvent>> readEvents(
  List<CalendarSource> selected,
  DateTime date,
) async {
  if (selected.isEmpty || selected.length > 100) {
    throw const FormatException('请选择 1 至 100 个日历');
  }
  final from = day(date), to = day(date, 1);
  final sources = {for (final s in selected) s.id: s};
  final data = await officeChannel.invokeListMethod<Map>('events', {
    'from': from.millisecondsSinceEpoch,
    'to': to.millisecondsSinceEpoch,
    'ids': sources.keys.toList(),
  });
  if (data == null) throw const FormatException('日历读取失败');
  final rows = <OfficeEvent>[];
  for (final item in data) {
    final source = sources[item['source']];
    if (source == null) continue;
    final start = DateTime.fromMillisecondsSinceEpoch(item['start']);
    final end = DateTime.fromMillisecondsSinceEpoch(item['end']);
    if (!start.isBefore(to) || !end.isAfter(from) || !end.isAfter(start)) {
      continue;
    }
    final title = (item['title'] as String).trim();
    rows.add(
      OfficeEvent(
        source,
        title.isEmpty ? '无标题会议' : title,
        item['location'],
        start,
        end,
        busy: item['busy'],
        all: item['all'],
      ),
    );
  }
  return rows..sort((a, b) => a.start.compareTo(b.start));
}
