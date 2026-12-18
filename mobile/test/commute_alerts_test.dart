import 'package:ai_assistant/commute_alerts.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/hk_traffic.dart';
import 'package:ai_assistant/morning.dart';
import 'package:ai_assistant/travel_weather.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  const city = City('香港', '中国', 'HK', '', 'Asia/Hong_Kong', 22, 114);
  final now = DateTime.utc(2026, 12, 18, 0, 15);
  final commute = Commute(
    '私人地址',
    540,
    30,
    10,
    {1, 5},
    road: ('H1', 'CH'),
    usual: 5,
  );
  final data = Morning(city, commute: commute);
  final report = RoadTime(trafficRoutes[commute.road]!, 12, now);
  test('only extra delay shifts a near-term departure with matching data', () {
    final c = Morning.decode(data.encode(null)).commute!;
    expect(
      c.adjustment(city, now, [report])!.leave.toUtc(),
      DateTime.utc(2026, 12, 18, 0, 13),
    );
    for (final r in [
      RoadTime(report.route, 4, now),
      RoadTime(trafficRoutes.values.last, 29, now),
      RoadTime(report.route, 29, now.subtract(const Duration(minutes: 10))),
    ]) {
      expect(c.adjustment(city, now, [r]), isNull);
    }
    expect(
      c.adjustment(city, now.add(const Duration(minutes: 5)), [report]),
      isNull,
    );
    expect(
      () => Commute('x', 540, 30, 10, {1}, road: ('H1', 'CH'), usual: 31),
      throwsFormatException,
    );
  });
  test('next slot for each weekday preserves midnight and skips DST gaps', () {
    final late = Morning(
      city,
      commute: Commute('A', 15, 30, 10, {1, 2, 3, 4, 5, 6, 7}),
    );
    final slots = departures(late, DateTime.utc(2026, 12, 18, 15, 40));
    expect(slots, hasLength(7));
    expect(slots.values.every((t) => t.hour == 23 && t.minute == 35), isTrue);
    expect(slots[DailyAlert.commuteStart + 5]!.day, 25);
    const ny = City('纽约', '美国', 'US', '', 'America/New_York', 40, -74);
    final spring = Morning(ny, commute: Commute('B', 150, 10, 0, {7}));
    expect(
      departures(spring, DateTime.utc(2026, 3, 7, 18)).values.single.day,
      15,
    );
  });
  testWidgets('permission, base alerts, rerun, cancellation and revocation', (
    t,
  ) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final today = DateTime.now().toUtc();
    final now = DateTime.utc(
      today.year,
      today.month,
      today.day + 12 - today.weekday,
      0,
      15,
    );
    final report = RoadTime(trafficRoutes[commute.road]!, 12, now);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final store = TestStore()..rows = [data.encode(null)];
    var allowed = false, shows = 0, dropMonday = true;
    final slots = <int, Map>{DailyAlert.careStart: {}, DailyAlert.id: {}};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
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
              for (final key in slots.keys) {'id': key},
            ];
          case 'cancel':
            slots.remove(call.arguments['id']);
            return null;
          case 'zonedSchedule':
            if (dropMonday && call.arguments['id'] == DailyAlert.commuteStart) {
              return null;
            }
            slots[call.arguments['id']] = call.arguments;
            return null;
          case 'show':
            expect(call.arguments['id'], DailyAlert.trafficId);
            expect(call.arguments.toString(), isNot(contains('私人地址')));
            shows++;
            return null;
          default:
            throw StateError(call.method);
        }
      },
    );
    Future<bool> sync([bool? enable]) =>
        CommuteAlerts.sync(store, enable: enable, clock: now);
    expect(await sync(), isFalse);
    await expectLater(sync(true), throwsFormatException);
    allowed = true;
    await expectLater(sync(true), throwsStateError);
    expect(slots.keys, unorderedEquals([DailyAlert.careStart, DailyAlert.id]));
    dropMonday = false;
    expect(await sync(true), isTrue);
    expect(slots, hasLength(4));
    expect(
      slots[DailyAlert.commuteStart + 4]!['scheduledDateTime'],
      contains('08:20'),
    );
    expect(slots.toString(), isNot(contains('私人地址')));
    expect(DailyAlert.opensBrief(DailyAlert.commuteStart), isTrue);
    expect(DailyAlert.opensBrief(DailyAlert.trafficId), isTrue);
    Future<void> check(Future<List<RoadTime>> Function() fetch) =>
        CommuteAlerts.check(store: store, clock: now, fetch: fetch);
    await expectLater(
      check(() async => throw StateError('offline')),
      throwsStateError,
    );
    expect(slots, hasLength(4));
    await check(() async {
      await sync(false);
      return [report];
    });
    expect(shows, 0);
    expect(slots, hasLength(2));
    await sync(true);
    await check(() async => [report]);
    await check(() async => throw StateError('unexpected repeat'));
    expect(shows, 1);
    allowed = false;
    await expectLater(sync(), throwsFormatException);
    expect(slots.keys, unorderedEquals([DailyAlert.careStart, DailyAlert.id]));
    allowed = true;
    expect(await sync(), isFalse);
  });
}
