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
    final plugin = DailyAlert.plugin;
    final requested = enable ?? previous == true;
    final allowed =
        requested && await DailyAlert.allowed(request: enable == true);
    if (!allowed) {
      // Keep false until cancellations succeed, so an interrupted cleanup retries.
      await prefs.setBool(key, false);
    }
    final ids = (await plugin.pendingNotificationRequests())
        .map((p) => p.id)
        .where(DailyAlert.isCare)
        .toSet();
    if (!allowed) {
      for (final id in ids) {
        await plugin.cancel(id: id);
      }
      await prefs.remove(key);
      if (requested) throw const FormatException('系统通知未授权，计划提醒已关闭');
      return off;
    }
    zones.initializeTimeZones();
    final location = tz.getLocation(
      (await FlutterTimezone.getLocalTimezone()).identifier,
    );
    final rows = await store.read();
    final all = careDates(rows.map(Care.decode), tz.TZDateTime.now(location));
    final dates = all.take(DailyAlert.careLimit).toList();
    await prefs.setBool(key, true);
    for (final id in ids.where(
      (v) => v >= DailyAlert.careStart + dates.length,
    )) {
      await plugin.cancel(id: id);
    }
    for (final (index, date) in dates.indexed) {
      await plugin.zonedSchedule(
        id: DailyAlert.careStart + index,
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
    return (
      enabled: true,
      scheduled: dates.length,
      pending: all.length - dates.length,
    );
  }
}
