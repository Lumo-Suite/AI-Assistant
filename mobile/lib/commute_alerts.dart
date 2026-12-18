import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'daily_alert.dart';
import 'hk_traffic.dart';
import 'itinerary.dart';
import 'memory_store.dart';
import 'morning.dart';

DeviceMemoryStore morningStore() =>
    DeviceMemoryStore(name: 'assistant.morning.v1');

Map<int, tz.TZDateTime> departures(Morning data, DateTime now) {
  final c = data.commute;
  final dates = <int, tz.TZDateTime>{};
  if (c == null) return dates;
  final today = cityTime(data.city, now);
  ensureTravelZones();
  final location = tz.getLocation(data.city.zone);
  // One slot per arrival weekday. A midnight arrival may require leaving the day before.
  for (var i = 0; i <= 8; i++) {
    final arrival = DateTime.utc(
      today.year,
      today.month,
      today.day + i,
      c.arrival ~/ 60,
      c.arrival % 60,
    );
    if (!c.days.contains(arrival.weekday)) continue;
    final id = DailyAlert.commuteStart + arrival.weekday - 1;
    if (dates.containsKey(id)) continue;
    try {
      final leave = instant(
        localStamp(arrival),
        data.city.zone,
      ).subtract(Duration(minutes: c.minutes + c.buffer));
      if (leave.isAfter(now)) dates[id] = tz.TZDateTime.from(leave, location);
    } on FormatException {
      // Skip an ambiguous or missing local time without losing the other weekdays.
      continue;
    }
  }
  return dates;
}

class CommuteAlerts {
  static const key = 'assistant.commute.alerts.v1';
  static const _last = 'assistant.commute.warned.v1';
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'commute_departure',
      '出发提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );
  static Future<void>? _tail;
  static Future<bool> sync(MemoryStore store, {bool? enable, DateTime? clock}) {
    final operation = (_tail ?? Future<void>.value()).then(
      (_) => _sync(store, enable, clock),
    );
    final current = operation.then<void>((_) {}, onError: (Object _) {});
    _tail = current;
    current.then((_) {
      if (identical(current, _tail)) _tail = null;
    });
    return operation;
  }

  static Future<bool> _sync(
    MemoryStore store,
    bool? enable,
    DateTime? clock,
  ) async {
    if (!DailyAlert.supported) return false;
    final prefs = SharedPreferencesAsync();
    final previous = await prefs.getBool(key);
    if (previous == null && enable != true) return false;
    await DailyAlert.start();
    final requested = enable ?? previous == true;
    final record = requested ? (await store.read()).singleOrNull : null;
    final data = record == null ? null : Morning.decode(record);
    final allowed =
        data?.commute != null &&
        await DailyAlert.allowed(request: enable == true);
    final plugin = DailyAlert.plugin;
    if (!allowed) {
      await prefs.setBool(key, false);
      for (var i = 0; i < DailyAlert.commuteLimit; i++) {
        await plugin.cancel(id: DailyAlert.commuteStart + i);
      }
      await plugin.cancel(id: DailyAlert.trafficId);
      await prefs.remove(_last);
      await prefs.remove(key);
      if (data?.commute != null) throw const FormatException('通知未获授权，出发提醒已关闭');
      return false;
    }
    final dates = departures(data!, clock ?? DateTime.now());
    final first = previous != true;
    if (first) await prefs.setBool(key, false);
    try {
      await _schedule(dates);
      if (first) await prefs.setBool(key, true);
    } catch (_) {
      if (first) await _sync(store, false, clock);
      rethrow;
    }
    return true;
  }

  static Future<void> _schedule(Map<int, tz.TZDateTime> dates) async {
    final plugin = DailyAlert.plugin;
    for (final entry in dates.entries) {
      await plugin.zonedSchedule(
        id: entry.key,
        title: 'AI Assistant',
        body: '已到计划出发时间，请打开消息中心查看',
        scheduledDate: entry.value,
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    final pending = (await plugin.pendingNotificationRequests())
        .map((r) => r.id)
        .toSet();
    for (final id in pending) {
      if (DailyAlert.isCommute(id) && !dates.containsKey(id)) {
        await plugin.cancel(id: id);
      }
    }
    if (!pending.containsAll(dates.keys)) {
      throw StateError('missing commute reminder');
    }
  }

  static Future<void> check({
    MemoryStore? store,
    DateTime? clock,
    Future<List<RoadTime>> Function()? fetch,
  }) async {
    if (!DailyAlert.supported) return;
    final prefs = SharedPreferencesAsync();
    if (await prefs.getBool(key) != true) return;
    final db = store ?? morningStore();
    final record = (await db.read()).singleOrNull;
    if (record == null) return;
    final data = Morning.decode(record);
    final c = data.commute;
    if (c == null || c.road == null || data.city.zone != 'Asia/Hong_Kong') {
      return;
    }
    final now = clock ?? DateTime.now();
    final normal = c.next(data.city, now).leave;
    if (!normal.isAfter(now) ||
        normal.difference(now) > const Duration(hours: 1)) {
      return;
    }
    final slot = sha256
        .convert(utf8.encode('${normal.millisecondsSinceEpoch}'))
        .toString();
    if (await prefs.getString(_last) == slot) return;
    await DailyAlert.start();
    if (!await DailyAlert.allowed()) return;
    final client = http.Client();
    try {
      final times = await (fetch?.call() ?? fetchTraffic(client));
      if ((await db.read()).singleOrNull?.revision != record.revision ||
          await prefs.getBool(key) != true ||
          await prefs.getString(_last) == slot ||
          !await DailyAlert.allowed()) {
        return;
      }
      final instant = clock ?? DateTime.now();
      final shift = c.adjustment(data.city, instant, times);
      if (shift == null ||
          shift.leave.isAfter(instant) ||
          !normal.isAfter(instant)) {
        return;
      }
      await DailyAlert.plugin.show(
        id: DailyAlert.trafficId,
        title: 'AI Assistant',
        body: '路况有变化，请打开消息中心核对出发时间',
        notificationDetails: _details,
      );
      await prefs.setString(_last, slot);
    } finally {
      client.close();
    }
  }
}
