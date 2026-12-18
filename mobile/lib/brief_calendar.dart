import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agenda.dart';
import 'office_calendar.dart';

const briefCalendarKey = 'brief.calendar.sources.v1';
const briefHiddenKey = 'brief.calendar.hidden.v1';

String _key(List<Object> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

String sourceKey(CalendarSource source) =>
    _key([source.id, source.account, source.name]);

String meetingKey(OfficeEvent event) => _key([
  sourceKey(event.source),
  event.title,
  event.start.millisecondsSinceEpoch,
  event.end.millisecondsSinceEpoch,
]);

Future<List<OfficeEvent>> briefEvents(List<String> keys, DateTime now) async {
  if (keys.isEmpty) return [];
  final choices = await readCalendars();
  final picked = choices.where((s) => keys.contains(sourceKey(s))).toList();
  if (picked.length != keys.length ||
      picked.map(sourceKey).toSet().length != keys.length) {
    throw const FormatException('日历已变化，请重新选择');
  }
  return readEvents(picked, now);
}

class MeetingVisibility {
  MeetingVisibility(this.prefs);
  final SharedPreferencesAsync prefs;
  final _hidden = <String, int>{};

  Future<void> read(DateTime now) async {
    final raw = await prefs.getString(briefHiddenKey);
    _hidden.clear();
    if (raw == null) return;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    for (final item in map.entries) {
      if (item.value is int &&
          item.value > now.millisecondsSinceEpoch &&
          item.value <= day(now, 1).millisecondsSinceEpoch) {
        _hidden[item.key] = item.value;
      }
    }
  }

  bool hidden(OfficeEvent event, DateTime now) =>
      (_hidden[meetingKey(event)] ?? 0) > now.millisecondsSinceEpoch;

  Future<void> update(
    OfficeEvent? event,
    DateTime now, {
    bool ignore = false,
  }) async {
    final next = Map.of(_hidden);
    if (event == null) {
      next.clear();
    } else {
      final later = now.add(const Duration(minutes: 15));
      final tomorrow = day(now, 1);
      final until = ignore || later.isAfter(tomorrow) ? tomorrow : later;
      next[meetingKey(event)] = until.millisecondsSinceEpoch;
    }
    if (next.isEmpty) {
      await prefs.remove(briefHiddenKey);
    } else {
      await prefs.setString(briefHiddenKey, jsonEncode(next));
    }
    _hidden
      ..clear()
      ..addAll(next);
  }
}
