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
                for (final id in slots.keys) {'id': id},
              ];
            case 'cancel':
              slots.remove(call.arguments['id']);
              return null;
            case 'zonedSchedule':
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
      expect((await CareAlerts.sync(store, enable: true)).scheduled, 1);
      final first = slots[DailyAlert.careStart]!;
      expect(first.toString(), isNot(contains('private')));
      expect(first['body'], '有计划到期，请打开消息中心查看');
      expect(DailyAlert.opensBrief(first['id']), isTrue);
      store.rows = [
        medicine.change(paused: true).record(),
        visit.complete(at).record(),
      ];
      expect((await CareAlerts.sync(store)).scheduled, 0);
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
      await CareAlerts.sync(store, enable: false);
      expect(slots.keys, unorderedEquals([DailyAlert.id, DailyAlert.flightId]));
    },
  );
}
