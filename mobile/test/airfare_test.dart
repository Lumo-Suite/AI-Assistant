import 'dart:convert';

import 'package:ai_assistant/actions.dart';
import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/airfare.dart';
import 'package:ai_assistant/source_page.dart';
import 'package:ai_assistant/source_watch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final now = DateTime.now();
  final date = isoDay(now.add(const Duration(days: 30)));
  final route = FareRoute('dub', 'stn', date, 1500);
  http.Response feed(
    num? amount, {
    String currency = 'EUR',
    String to = 'STN',
    String? day,
  }) => http.Response(
    jsonEncode({
      'size': amount == null ? 0 : 1,
      'fares': [
        if (amount != null)
          {
            'outbound': {
              'departureAirport': {'iataCode': 'DUB'},
              'arrivalAirport': {'iataCode': to},
              'departureDate': '${day ?? date}T21:55:00',
              'arrivalDate': '${day ?? date}T23:15:00',
              'flightNumber': 'FR288',
              'price': {'currencyCode': currency, 'value': amount},
            },
          },
      ],
    }),
    200,
  );
  test(
    'fixed airport and day, EUR cents, no redirects and reject partial fares',
    () async {
      expect(fareCents('0.01'), 1);
      expect(euros(fareCents('14.90')), '€14.90');
      expect(() => fareCents('0.001'), throwsFormatException);
      expect(() => FareRoute('DUB', 'dub', date, null), throwsFormatException);
      expect(
        () => FareRoute('DUB', 'STN', '2027-02-29', null),
        throwsFormatException,
      );
      final quote = await route.read(
        MockClient((r) async {
          expect(r.url.host, 'www.ryanair.com');
          expect(r.url.queryParameters['outboundDepartureDateTo'], date);
          expect(r.url.queryParameters['outboundDepartureDateFrom'], date);
          expect(r.followRedirects, isFalse);
          return feed(14.99);
        }),
      );
      expect(quote!.cents, 1499);
      for (final response in [
        feed(10, to: 'LGW'),
        feed(20, currency: 'USD'),
        feed(21, day: '2020-01-01'),
        feed(-1),
        http.Response('{}', 200),
        http.Response('', 302),
      ]) {
        await expectLater(
          route.read(MockClient((r) async => response)),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'changes, no quote, retry, and repeat across persisted history',
    () async {
      var w = SourceWatch.airfare(route);
      Future<void> check(http.Response response) async {
        await w.check(MockClient((r) async => response), now);
        w = SourceWatch.from(w.save());
      }

      await check(feed(20));
      expect(w.unread, 0);
      await check(feed(15));
      expect(w.unread, 1);
      expect(w.history.first.item.summary, contains('降价 €5.00'));
      expect(w.history.first.item.summary, contains('达到目标价'));
      await check(feed(15));
      expect(w.history.length, 2);
      await check(http.Response('', 429));
      expect(w.quote!.cents, 1500);
      expect(w.fareStatus, contains('上次报价'));
      expect(w.failure, isNotNull);
      await check(feed(16));
      expect(w.unread, 1);
      await check(feed(15));
      expect(w.unread, 2);
      await check(feed(null));
      expect(w.quote, isNull);
      expect(w.fareStatus, '暂无报价');
      await check(feed(15));
      expect(w.history.first.item.summary, contains('重新有报价'));
      expect(w.unread, 3);
    },
  );
  test('hourly checking excludes paused and expired routes', () async {
    final store = TestStore();
    store.rows.addAll([
      SourceWatch.airfare(route).save(),
      (SourceWatch.airfare(route)..paused = true).save(),
      SourceWatch.airfare(FareRoute('DUB', 'STN', '2020-01-01', null)).save(),
    ]);
    var count = 0;
    for (final minute in [0, 5, 59, 60]) {
      await checkSources(
        store: store,
        clock: now.add(Duration(minutes: minute)),
        background: true,
        openClient: () => MockClient((_) async {
          count++;
          return feed(12);
        }),
      );
    }
    expect(count, 2);
    final w = SourceWatch.from(store.rows.last);
    expect(w.unread, 1);
    expect(w.history.length, 1);
  });

  testWidgets(
    'phone adds a route, opens its price history and defers the brief',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore();
      int schedules = 0;
      await t.pumpWidget(
        MaterialApp(
          home: SourcePage(
            store: store,
            client: () => MockClient((_) async => feed(14.99)),
            schedule: () async {
              schedules++;
            },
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

      await tap(find.byTooltip('监测机票'));
      for (final (i, value) in ['DUB', 'STN', '15'].indexed) {
        await t.enterText(find.byType(TextField).at(i), value);
      }
      await tap(find.text('查询并监测'));
      expect(schedules, 1);
      expect(find.textContaining('达到目标价'), findsOneWidget);
      await tap(find.text(route.label));
      expect(find.text('前往航司核价'), findsOneWidget);
      await tap(find.byTooltip('修改目标价'));
      await t.enterText(find.byType(TextFormField), '10.123');
      await tap(find.text('保存目标价'));
      expect(find.textContaining('最多两位小数'), findsOneWidget);
      await t.enterText(find.byType(TextFormField), '12.99');
      await tap(find.text('保存目标价'));
      final updated = SourceWatch.from(store.rows.single);
      expect(updated.fare!.target, 1299);
      expect(updated.history.single.item.title, contains('€14.99'));
      expect(updated.fareStatus, isNot(contains('达到目标价')));
      await t.pumpWidget(
        MaterialApp(
          home: Brief(
            agenda: Agenda(SharedPreferencesAsync()),
            sources: store,
            save: (_) async => true,
            edit: (_) async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('€14.99'), findsOneWidget);
      await tap(find.byTooltip('机票操作'));
      await tap(find.text('今天忽略'));
      expect(find.text(route.label), findsNothing);
      expect(SourceWatch.from(store.rows.single).quietUntil, day(now, 1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
