import 'dart:convert';

import 'package:ai_assistant/actions.dart';
import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ai_assistant/morning.dart';
import 'package:ai_assistant/morning_page.dart';
import 'package:ai_assistant/travel_weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  const tokyo = City('东京', '日本', 'JP', '', 'Asia/Tokyo', 35, 139);
  const ny = City('纽约', '美国', 'US', '', 'America/New_York', 40, -74);
  testWidgets('Hong Kong road selection validates duration on small phone', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    const hk = City('香港', '中国', 'HK', '', 'Asia/Hong_Kong', 22, 114);
    final store = TestStore()
      ..rows = [
        Morning(hk, commute: Commute('office', 540, 30, 10, {1})).encode(null),
      ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(children: [MorningPanel(store: store)]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text(hk.label));
    await t.pumpAndSettle();
    final dropdown = find.byType(DropdownButtonFormField<(String, String)>);
    await t.ensureVisible(dropdown);
    await t.pumpAndSettle();
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await t.tap(find.textContaining('告士打道').last);
    await t.pumpAndSettle();
    final input = find.widgetWithText(TextFormField, '全程中该路段平时耗时（分）');
    await t.ensureVisible(input);
    await t.enterText(input, '31');
    await t.tap(find.text('保存设置'));
    await t.pumpAndSettle();
    expect(find.textContaining('全程时长之间'), findsOneWidget);
    await t.enterText(input, '5');
    await t.tap(find.text('保存设置'));
    await t.pumpAndSettle();
    final c = Morning.decode(store.rows.single).commute!;
    expect(c.road, ('H1', 'CH'));
    expect(c.usual, 5);
    expect(t.takeException(), isNull);
  });
  test(
    'commute handles next working day and previous calendar day departure',
    () {
      final route = Commute('A & B #2', 15, 30, 10, {1, 2, 3, 4, 5});
      final times = route.next(tokyo, DateTime.utc(2026, 12, 18, 1));
      expect(times.arrive.toUtc(), DateTime.utc(2026, 12, 20, 15, 15));
      expect(times.leave.toUtc(), DateTime.utc(2026, 12, 20, 14, 35));
      expect(
        route.maps(false).queryParameters['destination'],
        route.destination,
      );
      expect(route.maps(true).queryParameters['daddr'], route.destination);
      expect(() => Commute('a', 100, 20, 0, {}), throwsFormatException);
      expect(() => Commute('a', 100, 0, 10, {1}), throwsFormatException);
    },
  );
  test('nonexistent and ambiguous arrival times are not guessed', () {
    expect(
      () =>
          Commute('a', 150, 10, 5, {7}).next(ny, DateTime.utc(2026, 3, 7, 18)),
      throwsFormatException,
    );
    expect(
      () =>
          Commute('a', 90, 10, 5, {7}).next(ny, DateTime.utc(2026, 10, 31, 18)),
      throwsFormatException,
    );
  });
  testWidgets(
    'background during commute editing preserves the active save target',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final store = TestStore()
        ..rows.add(
          Morning(
            tokyo,
            commute: Commute('office', 540, 30, 10, {1}),
          ).encode(null),
        );
      await t.pumpWidget(
        MaterialApp(
          home: Brief(
            agenda: Agenda(SharedPreferencesAsync()),
            morningStore: store,
            save: (_) async => true,
            edit: (_) async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text(tokyo.label));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField).first, '另一个办公点');
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
        if (state != AppLifecycleState.paused) await t.pump();
      }
      await t.pumpAndSettle();
      await t.tap(find.text('保存设置'));
      await t.pumpAndSettle();
      expect(Morning.decode(store.rows.single).commute!.destination, '另一个办公点');
      await t.pumpWidget(const SizedBox());
    },
  );

  test('forecast by local day and cache expiry survive reopen', () {
    final now = DateTime.utc(2026, 12, 18, 16);
    final morning = Morning(tokyo, auto: true).withWeather([
      WeatherDay('2026-12-18', 1, 5, 0),
      WeatherDay('2026-12-19', 2, 14, 80),
    ], now);
    final record = morning.encode(null);
    expect(record.searchable, isFalse);
    final data = Morning.decode(record);
    expect(data.summary(now), contains('雨伞'));
    expect(data.stale(now), isFalse);
    expect(data.stale(now.add(const Duration(hours: 3))), isTrue);
    expect(data.forecast(now.add(const Duration(days: 1))), isNull);
    expect(() => data.withWeather([], now), throwsFormatException);
  });
  testWidgets(
    'phone selects city, configures commute, updates and retains weather offline',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore();
      var queries = 0;
      final client = MockClient((request) async {
        expect(request.url.toString(), isNot(contains('office')));
        if (request.url.path == '/v1/search') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'results': [
                  request.url.queryParameters['name'] == 'Tokyo' ? tokyo : ny,
                ],
              }),
            ),
            200,
          );
        }
        expect(request.url.queryParameters['timezone'], 'Asia/Tokyo');
        if (queries++ > 0) return http.Response('', 503);
        const low = 'temperature_2m_min',
            high = 'temperature_2m_max',
            rain = 'precipitation_probability_max';
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'daily_units': {low: '°C', high: '°C', rain: '%'},
              'daily': {
                'time': [isoDay(cityTime(tokyo, DateTime.now()))],
                low: [3],
                high: [10],
                rain: [80],
              },
            }),
          ),
          200,
        );
      });
      addTearDown(client.close);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [MorningPanel(store: store, client: client)],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('天气与通勤'));
      await t.enterText(find.byType(TextField), '东京');
      await tap(find.byTooltip('查找城市'));
      await tap(find.text(tokyo.label));
      await tap(find.text('通勤计划'));
      await t.enterText(find.byType(TextFormField).first, 'office');
      await tap(find.text('保存设置'));
      expect(queries, 0);
      expect(Morning.decode(store.rows.single).commute!.destination, 'office');
      await tap(find.byTooltip('更新天气'));
      expect(find.textContaining('降水概率 80%'), findsOneWidget);
      await tap(find.byTooltip('更新天气'));
      expect(find.textContaining('降水概率 80%'), findsOneWidget);
      expect(find.textContaining('更新失败'), findsOneWidget);
      await tap(find.text('查看通勤路线'));
      await tap(find.text('取消'));
      await tap(find.text(tokyo.label));
      await t.enterText(find.byType(TextField).first, '纽约');
      await tap(find.byTooltip('查找城市'));
      await tap(find.text(ny.label));
      await tap(find.text('保存设置'));
      expect(find.textContaining('降水概率 80%'), findsNothing);
      expect(Morning.decode(store.rows.single).weather, isEmpty);
      await tap(find.text(ny.label));
      await tap(find.byTooltip('清除天气与通勤'));
      await tap(find.text('清除'));
      expect(store.rows, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
