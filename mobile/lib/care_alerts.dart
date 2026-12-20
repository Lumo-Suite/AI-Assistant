import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import 'care.dart';
import 'daily_alert.dart';
import 'memory_store.dart';

List<tz.TZDateTime> careDates(Iterable<Care> rows, tz.TZDateTime now) {
  final slots = <tz.TZDateTime>{};
  final today = DateTime.utc(now.year, now.month, now.day);
  for (final row in rows) {
    final time = row.next;
    if (row.paused || time == null) continue;
    final start = DateTime.utc(time.year, time.month, time.day);
    final elapsed = today.difference(start).inDays;
    if (row.additionalMinutes.isNotEmpty) {
      final first = elapsed > 0 ? elapsed : 0;
      for (var i = first; i == first || i - elapsed <= 28; i++) {
        for (final minute in row.dailyMinutes) {
          if (i == 0 && minute < time.hour * 60 + time.minute) continue;
          final at = tz.TZDateTime(
            now.location,
            time.year,
            time.month,
            time.day + i,
            minute ~/ 60,
            minute % 60,
          );
          if (at.isAfter(now)) slots.add(at);
        }
      }
      continue;
    }
    if (row.week case final week?) {
      // Iterate local calendar days so a change in UTC offset cannot shift a workout.
      final first = elapsed > 0 ? elapsed : 0;
      for (var i = first; i == first || i - elapsed <= 28; i++) {
        final at = tz.TZDateTime(
          now.location,
          time.year,
          time.month,
          time.day + i,
          time.hour,
          time.minute,
        );
        if (at.isAfter(now) && week.weekdays.contains(at.weekday)) {
          slots.add(at);
        }
      }
      continue;
    }
    final stride = row.interval;
    var offset = stride > 0 && elapsed > 0 ? (elapsed ~/ stride) * stride : 0;
    do {
      final at = tz.TZDateTime(
        now.location,
        time.year,
        time.month,
        time.day + offset,
        time.hour,
        time.minute,
      );
      if (at.isAfter(now)) slots.add(at);
      if (stride == 0) break;
      offset += stride;
    } while (offset - elapsed <= 28);
  }
  return slots.toList()..sort();
}

List<tz.TZDateTime> scheduledCareDates(
  List<Care> rows,
  tz.TZDateTime now,
  List<tz.TZDateTime> all,
) {
  if (all.length <= DailyAlert.careLimit) return all;
  final reserved = <tz.TZDateTime>{};
  for (final row in rows) {
    if (row.kind == CareKind.medicine || row.kind == CareKind.visit) {
      final next = careDates([row], now).firstOrNull;
      if (next != null) reserved.add(next);
    }
  }
  final dates = all
      .where(reserved.contains)
      .take(DailyAlert.careLimit)
      .toList();
  dates.addAll(
    all
        .where((date) => !reserved.contains(date))
        .take(DailyAlert.careLimit - dates.length),
  );
  return dates..sort();
}

typedef CareAlertStatus = ({bool enabled, int scheduled, int pending});

class CareAlerts {
  static const key = 'assistant.care.notifications.v1';
  static Future<void>? _tail;
  static Future<CareAlertStatus> sync(MemoryStore store, {bool? enable}) {
    final operation = (_tail ?? Future<void>.value()).then(
      (_) => _update(store, enable),
    );
    final current = operation.then<void>((_) {}, onError: (Object _) {});
    _tail = current;
    current.then((_) {
      if (identical(_tail, current)) _tail = null;
    });
    return operation;
  }

  static Future<CareAlertStatus> _update(
    MemoryStore store,
    bool? enable,
  ) async {
    const off = (enabled: false, scheduled: 0, pending: 0);
    if (!DailyAlert.supported) return off;
    final prefs = SharedPreferencesAsync();
    final previous = await prefs.getBool(key);
    if (previous == null && enable == null) return off;
    await DailyAlert.start();
    final requested = enable ?? previous == true;
    final allowed =
        requested && await DailyAlert.allowed(request: enable == true);
    if (!allowed) {
      await _disable(prefs);
      if (requested) throw const FormatException('系统通知未授权，计划提醒已关闭');
      return off;
    }
    zones.initializeTimeZones();
    final location = tz.getLocation(
      (await FlutterTimezone.getLocalTimezone()).identifier,
    );
    final rows = (await store.read()).map(Care.decode).toList();
    final now = tz.TZDateTime.now(location);
    final all = careDates(rows, now);
    final dates = scheduledCareDates(rows, now, all);
    final first = previous != true;
    if (first) await prefs.setBool(key, false);
    try {
      await _schedule(dates, clearDelivered: !rows.any((r) => r.due(now)));
      if (first) await prefs.setBool(key, true);
    } catch (_) {
      if (first) await _disable(prefs);
      rethrow;
    }
    return (
      enabled: true,
      scheduled: dates.length,
      pending: all.length - dates.length,
    );
  }

  static Future<Map<int, String?>> _pending() async => {
    for (final r in await DailyAlert.plugin.pendingNotificationRequests())
      if (DailyAlert.isCare(r.id)) r.id: r.payload,
  };

  static Future<Set<int>> _delivered() async => {
    for (final r in await DailyAlert.plugin.getActiveNotifications())
      if (DailyAlert.isCare(r.id)) r.id!,
  };

  static Future<void> _disable(SharedPreferencesAsync prefs) async {
    // Keep false until cleanup succeeds, including after process interruption.
    await prefs.setBool(key, false);
    for (final id in (await _pending()).keys) {
      await DailyAlert.plugin.cancel(id: id);
    }
    for (final id in await _delivered()) {
      await DailyAlert.plugin.cancel(id: id);
    }
    if ((await _pending()).isNotEmpty || (await _delivered()).isNotEmpty) {
      throw StateError('care notification cancellation incomplete');
    }
    await prefs.remove(key);
  }

  static Future<void> _schedule(
    List<tz.TZDateTime> dates, {
    required bool clearDelivered,
  }) async {
    final plugin = DailyAlert.plugin;
    final pending = await _pending();
    // An ID can be reused after a plan changes. Check the instant as well.
    final expected = {
      for (final (index, date) in dates.indexed)
        DailyAlert.careStart + index: date.millisecondsSinceEpoch.toString(),
    };
    final cancel = {
      for (final item in pending.entries)
        if (!expected.containsKey(item.key) || expected[item.key] != item.value)
          item.key,
      if (clearDelivered) ...await _delivered(),
    };
    for (final id in cancel) {
      await plugin.cancel(id: id);
      pending.remove(id);
    }
    for (final (index, date) in dates.indexed) {
      final id = DailyAlert.careStart + index;
      if (pending.containsKey(id)) continue;
      await plugin.zonedSchedule(
        id: id,
        payload: expected[id],
        title: 'AI Assistant',
        body: '有计划到期，请打开消息中心查看',
        scheduledDate: date,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('personal_plans', '个人计划'),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    final actual = await _pending();
    if (actual.length != expected.length ||
        expected.entries.any((e) => actual[e.key] != e.value)) {
      throw StateError('care notification schedule incomplete');
    }
  }
}
