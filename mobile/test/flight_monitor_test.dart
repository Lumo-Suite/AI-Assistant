import 'dart:convert';

import 'package:ai_assistant/airport_board.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/flight_link.dart';
import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/itinerary_page.dart';
import 'package:ai_assistant/source_watch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final now = DateTime.utc(2026, 12, 18, 1);
  const date = '2026-12-18';
  final flight = HongKongFlight('hu 8492', false, 'PVG', date);
  MockClient board({
    String gate = '207',
    String status = 'Est at 10:10',
    String day = date,
    String destination = 'PVG',
    bool twice = false,
    DateTime? stamp,
    bool inbound = false,
  }) {
    final row = {
      'time': '08:50',
      'flight': [
        {'no': 'HX 236'},
        {'no': 'HU 8492'},
      ],
      'status': status,
      'terminal': 'T2',
      'gate': gate,
      'aisle': 'R',
      (inbound ? 'origin' : 'destination'): [destination],
    };
    return MockClient((r) async {
      expect(r.followRedirects, isFalse);
      expect(r.url.queryParameters, {
        'date': date,
        'arrival': 'false',
        'lang': 'en',
        'cargo': 'false',
      });
      expect(r.url.host, 'www.hongkongairport.com');
      return http.Response(
        jsonEncode([
          {
            'arrival': inbound,
            'date': day,
            'cargo': false,
            'lastUpdatedTime': (stamp ?? now).toIso8601String(),
            'list': [row, if (twice) row],
          },
        ]),
        200,
      );
    });
  }

  test(
    'Hong Kong time, codeshare, date, route, direction and ambiguous results',
    () async {
      expect(hkDate(DateTime.utc(2026, 12, 17, 16)), date);
      expect(normalizedFlight('GK 028'), 'GK28');
      final first = await flight.read(board());
      expect(first.delay(date), 80);
      expect(first.details(null), contains('登机口 207'));
      final overnight = await flight.read(
        board(status: 'Est at 00:05 (19/12/2026)'),
      );
      expect(overnight.delay(date), 915);
      for (final c in [
        board(day: '2026-12-17'),
        board(destination: 'NRT'),
        board(twice: true),
        board(inbound: true),
      ]) {
        await expectLater(flight.read(c), throwsFormatException);
      }
    },
  );
  test('duplicates, gate changes, withdrawn gates, cancellations and stale updates', () async {
    var w = SourceWatch.airport(flight, 'abc');
    Future<void> check(MockClient client) async {
      await w.check(client, now);
      w = SourceWatch.from(w.save());
    }

    await check(board());
    expect(w.unread, 1);
    await check(board());
    expect(w.unread, 1);
    await check(board(gate: '221'));
    expect(w.history.first.item.summary, contains('207 → 221'));
    await check(board(gate: ''));
    expect(w.history.first.item.summary, contains('221 → 待公布'));
    await check(board(status: 'Cancelled', gate: ''));
    expect(w.report!.cancelled, isTrue);
    expect(w.unread, 4);
    await check(board(stamp: now.subtract(const Duration(minutes: 5))));
    expect(w.failure, isNotNull);
    expect(w.report!.cancelled, isTrue);
    expect(w.unread, 4);
    expect(w.flightSummary(now), contains('历史通报'));
  });

  test('only the airport watch runs on the five minute schedule and stops after the flight window', () async {
    final store = TestStore();
    store.rows.add(SourceWatch.airport(flight, 'abc').save());
    int calls = 0;
    for (final minutes in [-3000, 0, 4, 5, 3000]) {
      await checkSources(
        store: store,
        clock: now.add(Duration(minutes: minutes)),
        openClient: () {
          calls++;
          return board();
        },
      );
    }
    expect(calls, 2);
    expect(SourceWatch.from(store.rows.single).history.length, 1);
  });

  test(
    'committed changes notify once per batch and identical reports stay quiet',
    () async {
      final store = TestStore();
      for (final key in ['one', 'two']) {
        store.rows.add(SourceWatch.airport(flight, key).save());
      }
      int calls = 0;
      for (final minutes in [0, 5, 10]) {
        await checkSources(
          store: store,
          clock: now.add(Duration(minutes: minutes)),
          openClient: () => board(gate: minutes == 10 ? '215' : '207'),
          onFlightChange: () async {
            expect(
              store.rows.every(
                (row) =>
                    SourceWatch.from(row).report?.gate ==
                    (minutes == 10 ? '215' : '207'),
              ),
              isTrue,
            );
            calls++;
          },
        );
        expect(calls, minutes == 10 ? 2 : 1);
      }
      expect(DailyAlert.opensBrief(DailyAlert.flightId), isTrue);
      expect(DailyAlert.opensBrief(DailyAlert.id), isTrue);
      expect(DailyAlert.opensBrief(17), isFalse);
      expect(DailyAlert.opensBrief(null), isFalse);
    },
  );
  test('old airport information stays visible without a fresh push', () async {
    final store = TestStore()
      ..rows.add(SourceWatch.airport(flight, 'old').save());
    await checkSources(
      store: store,
      clock: now,
      openClient: () => board(stamp: now.subtract(const Duration(minutes: 31))),
      onFlightChange: () async => fail('stale alert'),
    );
    expect(
      SourceWatch.from(store.rows.single).flightSummary(now),
      contains('历史通报'),
    );
  });
  final future = hkDate(DateTime.now().add(const Duration(days: 4)));
  final leg = Leg(LegKind.flight, LegState.booked, {
    '订单号': 'PRIVATE123',
    '名称': 'HU8492',
    '出发地': 'HKG',
    '目的地': 'PVG',
    '开始': '$future 08:50',
    '结束': '$future 11:20',
    '开始时区': 'Asia/Hong_Kong',
    '结束时区': 'Asia/Shanghai',
    '来源': '私人邮件',
  });
  test(
    'reschedule, cancellation and new order invalidate link, kit edits do not',
    () {
      final record = Reservation.revise(leg);
      final old = Reservation.decode(record);
      final link = flightLink(old);
      expect(flightLink(Reservation.decode(record.change())), link);
      expect(
        flightLink(Reservation.decode(Reservation.revise(leg))),
        isNot(link),
      );
      final changed = Leg(leg.kind, LegState.changed, {
        ...leg.fields,
        '开始': '$future 09:00',
      });
      expect(
        flightLink(Reservation.decode(Reservation.revise(changed, prior: old))),
        isNot(link),
      );
      final cancelled = Leg(leg.kind, LegState.cancelled, leg.fields);
      expect(
        flightLink(
          Reservation.decode(Reservation.revise(cancelled, prior: old)),
        ),
        isNull,
      );
    },
  );
  testWidgets(
    'phone confirmation links a future flight then order deletion removes the watch',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore()..rows.add(Reservation.revise(leg));
      final watches = TestStore();
      var schedules = 0;
      await t.pumpWidget(
        MaterialApp(
          home: ItineraryPage(
            store: store,
            flightStore: watches,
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

      await tap(find.text('香港机场动态'));
      await tap(find.text('取消'));
      expect(watches.rows, isEmpty);
      await tap(find.text('香港机场动态'));
      await tap(find.text('确认监测'));
      final row = watches.rows.single;
      expect(jsonEncode(row), isNot(contains('PRIVATE123')));
      expect(jsonEncode(row), isNot(contains('私人邮件')));
      expect(SourceWatch.from(row).airport!.airport, 'PVG');
      expect(SourceWatch.from(row).checked, isNull);
      await tap(find.text('HU8492 · 已确认'));
      await tap(find.byTooltip('删除本机行程'));
      await tap(find.text('确认删除'));
      expect(store.rows, isEmpty);
      expect(watches.rows, isEmpty);
      expect(schedules, 2);
      expect(t.takeException(), isNull);
    },
  );
}
