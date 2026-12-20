import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/care_alerts.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import 'knowledge_test.dart' show TestStore;

void main() {
  test('daily times keep local hours and reserve upcoming clinical alerts when slots fill', () {
    zones.initializeTimeZones();
    final loc = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(loc, 2026, 3, 7, 10);
    final plan = Care(
      CareKind.water,
      '饮水',
      '本人',
      DateTime(2026, 3, 5, 8),
      interval: 1,
      additionalMinutes: [660, 900, 1200],
    );
    final visit = Care(CareKind.visit, '复查', '本人', DateTime(2026, 4, 30, 9));
    final medication = Care(
      CareKind.medicine,
      '按医嘱',
      '本人',
      DateTime(2026, 3, 25, 9),
      interval: 1,
      additionalMinutes: [990],
    );
    final rows = [plan, plan, visit, medication];
    final all = careDates(rows, now);
    expect(all.first, tz.TZDateTime(loc, 2026, 3, 7, 11));
    expect(all.where((d) => d.day == 8 && d.month == 3).map((d) => d.hour), [
      8,
      11,
      15,
      20,
    ]);
    final selected = scheduledCareDates(rows, now, all);
    expect(selected, hasLength(48));
    expect(selected.toSet(), hasLength(48));
    expect(selected.first, all.first);
    expect(selected.last, tz.TZDateTime(loc, 2026, 4, 30, 9));
    expect(selected, contains(tz.TZDateTime(loc, 2026, 3, 25, 9)));
    expect(careDates([plan.change(paused: true)], now), isEmpty);
    expect(
      careDates([plan.complete(DateTime(2026, 3, 7, 11, 5))], now).first,
      tz.TZDateTime(loc, 2026, 3, 7, 15),
    );
  });
  test('custom workouts schedule only selected local days across DST', () {
    zones.initializeTimeZones();
    final loc = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(loc, 2026, 3, 7, 10);
    final row = Care(
      CareKind.exercise,
      '步行',
      '本人',
      DateTime(2026, 1, 1, 9, 15),
      week: ExerciseWeek(75, [2, 7]),
    );
    final dates = careDates([row, row], now);
    expect(dates, hasLength(8));
    expect(dates.first, tz.TZDateTime(loc, 2026, 3, 8, 9, 15));
    expect(
      dates.every(
        (d) => [2, 7].contains(d.weekday) && d.hour == 9 && d.minute == 15,
      ),
      isTrue,
    );
    expect(careDates([row.change(paused: true)], now), isEmpty);
    expect(
      careDates([row.complete(DateTime(2026, 3, 8, 10))], now).first,
      tz.TZDateTime(loc, 2026, 3, 10, 9, 15),
    );
  });
  test('unrecorded cycles stay due and subsequent reminders preserve local time across DST', () {
    zones.initializeTimeZones();
    final loc = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(loc, 2026, 3, 7, 10);
    final row = Care(
      CareKind.exercise,
      'workout',
      'sample',
      DateTime(2020, 1, 1, 9),
      interval: 1,
    );
    final dates = careDates([row, row], now);
    expect(dates, hasLength(28));
    expect(dates.first, tz.TZDateTime(loc, 2026, 3, 8, 9));
    expect(dates.every((e) => e.hour == 9), isTrue);
    expect(row.due(now), isTrue);
    expect(row.times, isEmpty);
    expect(careDates([row.change(paused: true)], now), isEmpty);
  });
  testWidgets(
    'plan notifications require permission and isolate other alerts',
    (t) async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = SharedPreferencesAsync();
      final calls = t.binding.defaultBinaryMessenger;
      calls.setMockMethodCallHandler(
        const MethodChannel('flutter_timezone'),
        (c) async => 'Asia/Shanghai',
      );
      final slots = <int, Map>{DailyAlert.flightId: {}, DailyAlert.id: {}};
      final delivered = <int>{DailyAlert.flightId};
      int? dropped, stuck;
      var scheduled = 0;
      var allowed = false;
      calls.setMockMethodCallHandler(
        const MethodChannel('dexterous.com/flutter/local_notifications'),
        (call) async {
          switch (call.method) {
            case 'initialize':
              return true;
            case 'getNotificationAppLaunchDetails':
              return null;
            case 'requestNotificationsPermission':
            case 'areNotificationsEnabled':
              return allowed;
            case 'pendingNotificationRequests':
              return [
                for (final id in slots.keys)
                  {'id': id, 'payload': slots[id]!['payload']},
              ];
            case 'getActiveNotifications':
              return [
                for (final id in delivered) {'id': id},
              ];
            case 'cancel':
              if (call.arguments['id'] == stuck) return null;
              slots.remove(call.arguments['id']);
              delivered.remove(call.arguments['id']);
              return null;
            case 'zonedSchedule':
              scheduled++;
              if (call.arguments['id'] == dropped) return null;
              slots[call.arguments['id']] = call.arguments;
              return null;
            default:
              throw StateError(call.method);
          }
        },
      );
      final at = DateTime(DateTime.now().year + 2, 1, 1, 9, 15);
      final medicine = Care(
        CareKind.medicine,
        'private medicine',
        'private owner',
        at,
        interval: 1,
      );
      final visit = Care(CareKind.visit, 'private visit', 'private owner', at);
      final store = TestStore()..rows = [medicine.record(), visit.record()];
      expect((await CareAlerts.sync(store)).enabled, isFalse);
      await expectLater(
        CareAlerts.sync(store, enable: true),
        throwsFormatException,
      );
      expect(await prefs.getBool(CareAlerts.key), isNull);
      allowed = true;
      final later = Care(
        CareKind.visit,
        'later',
        'owner',
        at.add(const Duration(hours: 1)),
      );
      store.rows.add(later.record());
      dropped = DailyAlert.careStart + 1;
      await expectLater(CareAlerts.sync(store, enable: true), throwsStateError);
      expect(await prefs.getBool(CareAlerts.key), isNull);
      expect(slots.keys, unorderedEquals([DailyAlert.id, DailyAlert.flightId]));
      dropped = null;
      store.rows.removeLast();
      expect((await CareAlerts.sync(store, enable: true)).scheduled, 1);
      final count = scheduled;
      await CareAlerts.sync(store);
      expect(scheduled, count);
      final first = slots[DailyAlert.careStart]!;
      expect(first.toString(), isNot(contains('private')));
      expect(first['body'], '有计划到期，请打开消息中心查看');
      expect(DailyAlert.opensBrief(first['id']), isTrue);
      store.rows = [later.record()];
      dropped = DailyAlert.careStart;
      await expectLater(CareAlerts.sync(store), throwsStateError);
      expect(await prefs.getBool(CareAlerts.key), isTrue);
      expect(slots.containsKey(DailyAlert.careStart), isFalse);
      dropped = null;
      await CareAlerts.sync(store);
      expect(
        slots[DailyAlert.careStart]!['scheduledDateTime'],
        contains('01-01T10:15'),
      );
      delivered.add(DailyAlert.careStart + 1);
      store.rows = [
        medicine.change(paused: true).record(),
        visit.complete(at).record(),
      ];
      expect((await CareAlerts.sync(store)).scheduled, 0);
      expect(delivered, {DailyAlert.flightId});
      expect(slots.keys, unorderedEquals([DailyAlert.id, DailyAlert.flightId]));
      store.rows = [medicine.complete(at).record()];
      expect((await CareAlerts.sync(store)).scheduled, 1);
      expect(
        slots[DailyAlert.careStart]!['scheduledDateTime'],
        contains('01-02T09:15'),
      );
      store.rows = [
        for (var i = 0; i < 50; i++)
          Care(
            CareKind.water,
            'private',
            'owner',
            at.add(Duration(hours: i)),
          ).record(),
      ];
      final status = await CareAlerts.sync(store);
      expect(status.pending, 2);
      expect(status.scheduled, 48);
      allowed = false;
      await expectLater(CareAlerts.sync(store), throwsFormatException);
      expect(slots.keys, unorderedEquals([DailyAlert.id, DailyAlert.flightId]));
      allowed = true;
      expect((await CareAlerts.sync(store)).enabled, isFalse);
      await CareAlerts.sync(store, enable: true);
      stuck = DailyAlert.careStart;
      delivered.add(stuck);
      await expectLater(
        CareAlerts.sync(store, enable: false),
        throwsStateError,
      );
      expect(await prefs.getBool(CareAlerts.key), isFalse);
      stuck = null;
      expect((await CareAlerts.sync(store)).enabled, isFalse);
      expect(await prefs.getBool(CareAlerts.key), isNull);
      expect(delivered, {DailyAlert.flightId});
      expect(slots.keys, unorderedEquals([DailyAlert.id, DailyAlert.flightId]));
    },
  );
}
