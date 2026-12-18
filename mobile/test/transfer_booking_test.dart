import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/transfer_booking.dart';
import 'package:ai_assistant/transfer_booking_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final route = TransferRoute('CDG', 'ORY', '2090-03-08 10:30', 'Europe/Paris');
  final passenger = TransferPassenger(
    'Test',
    'Sample',
    'test@example.org',
    '+33123456789',
    'demo-acct',
  );
  final offer = <String, dynamic>{
    'id': 'demo-offer',
    'type': 'transfer-offer',
    'transferType': 'PRIVATE',
    'start': {'dateTime': route.timestamp, 'locationCode': 'CDG'},
    'end': {'locationCode': 'ORY'},
    'vehicle': {'description': 'Van'},
    'serviceProvider': {'name': 'Demo', 'code': 'ABC'},
    'quotation': {
      'monetaryAmount': '63.70',
      'currencyCode': 'EUR',
      'isEstimated': false,
    },
    'methodsOfPaymentAccepted': ['TRAVEL_ACCOUNT'],
    'cancellationRules': [
      {
        'metricType': 'DAYS',
        'metricMin': '0',
        'metricMax': '1',
        'feeType': 'PERCENTAGE',
        'feeValue': '100',
      },
    ],
  };
  late TestStore journal;
  late DateTime now;
  late int submitted;
  late Map<String, dynamic> changes;
  late String mode;
  late MockClient client;
  late TransferBooking service;
  setUp(() {
    submitted = 0;
    journal = TestStore();
    now = DateTime.utc(2026, 12, 18);
    mode = 'ok';
    changes = {};
    client = MockClient((request) async {
      expect(
        request.url.host,
        mode == 'live' ? 'api.amadeus.com' : 'test.api.amadeus.com',
      );
      expect(request.followRedirects, isFalse);
      expect(request.method, 'POST');
      expect(request.headers['Authorization'], 'Bearer fake-token');
      if (request.url.path == '/v1/shopping/transfer-offers') {
        expect(jsonDecode(request.body), route.request);
        return http.Response(
          jsonEncode({
            'data': [
              {...offer, ...changes},
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/cancellation')) {
        expect(
          request.url.path,
          '/v1/ordering/transfer-orders/order-id/transfers/cancellation',
        );
        expect(request.url.queryParameters, {'confirmNbr': 'ABC123'});
        expect(request.body, isEmpty);
        expect(jsonDecode(journal.rows.single.body)['cancel'], 'pending');
        submitted++;
        return http.Response(
          jsonEncode({
            'data': {
              'confirmNbr': mode == 'mismatch' ? 'X' : 'ABC123',
              'reservationStatus': 'CANCELLED',
            },
          }),
          200,
        );
      }
      expect(request.url.path, '/v1/ordering/transfer-orders');
      expect(request.url.queryParameters, {'offerId': 'demo-offer'});
      expect(journal.rows, hasLength(1));
      expect(
        jsonDecode(request.body)['data']['payment']['paymentReference'],
        'demo-acct',
      );
      submitted++;
      if (mode == 'timeout') throw TimeoutException('lost reply');
      return http.Response(
        jsonEncode({
          'data': {
            'type': 'transfer-order',
            'id': 'order-id',
            'transfers': [
              {
                ...offer,
                'offerId': 'demo-offer',
                'status': 'CONFIRMED',
                'confirmNbr': 'ABC123',
                'methodOfPayment': 'TRAVEL_ACCOUNT',
                if (mode == 'price')
                  'quotation': {
                    'monetaryAmount': '73.70',
                    'currencyCode': 'EUR',
                    'isEstimated': false,
                  },
                if (mode == 'route') 'end': {'locationCode': 'LHR'},
              },
            ],
          },
        }),
        201,
      );
    });
    service = TransferBooking(client, journal, clock: () => now);
  });
  Future<TransferOffer> search() async =>
      (await service.search(route, 'fake-token')).single;
  for (final result in ['ok', 'mismatch']) {
    test('cancel once, persist $result and forbid stale repeat', () async {
      final saved = (await service.reserve(
        await search(),
        passenger,
        'fake-token',
        confirm: () async => true,
      ))!;
      await service.cancel(saved, 'fake-token', confirm: () async => false);
      expect(submitted, 1);
      mode = result;
      final operation = service.cancel(
        saved,
        'fake-token',
        confirm: () async => true,
      );
      if (result == 'ok') {
        expect(await operation, same(journal.rows.single));
      } else {
        await expectLater(operation, throwsFormatException);
      }
      final updated = journal.rows.single;
      expect(
        jsonDecode(updated.body)['cancel'],
        result == 'ok' ? 'confirmed' : 'pending',
      );
      for (final row in [saved, updated]) {
        await expectLater(
          service.cancel(row, 'fake-token', confirm: () async => true),
          throwsFormatException,
        );
      }
      expect(submitted, 2);
    });
  }
  test(
    'confirmation required once, private receipt and duplicate suppression',
    () async {
      final chosen = await search();
      expect(chosen.details, contains('取消费 100%'));
      expect(
        await service.reserve(
          chosen,
          passenger,
          'fake-token',
          confirm: () async => false,
        ),
        isNull,
      );
      expect(submitted, 0);
      final saved = await service.reserve(
        chosen,
        passenger,
        'fake-token',
        confirm: () async => true,
      );
      expect(jsonDecode(saved!.body)['number'], 'ABC123');
      expect(saved.allowed, isFalse);
      for (final s in [
        'fake-token',
        'demo-acct',
        passenger.email,
        passenger.phone,
      ]) {
        expect(jsonEncode(saved), isNot(contains(s)));
      }
      await expectLater(
        service.reserve(
          chosen,
          passenger,
          'fake-token',
          confirm: () async => true,
        ),
        throwsFormatException,
      );
      await expectLater(
        service.reserve(
          await search(),
          passenger,
          'fake-token',
          confirm: () async => true,
        ),
        throwsFormatException,
      );
      expect(submitted, 1);
    },
  );
  for (final failure in ['price', 'timeout', 'route']) {
    test(
      'uncertain $failure survives reopen and never retries automatically',
      () async {
        mode = failure;
        await expectLater(
          service.reserve(
            await search(),
            passenger,
            'fake-token',
            confirm: () async => true,
          ),
          throwsFormatException,
        );
        expect(jsonDecode(journal.rows.single.body)['number'], isNull);
        service = TransferBooking(client, journal, clock: () => now);
        await expectLater(
          service.reserve(
            await search(),
            passenger,
            'fake-token',
            confirm: () async => true,
          ),
          throwsFormatException,
        );
        expect(submitted, 1);
      },
    );
  }
  test('terms, eligibility, route and age checked before submission', () async {
    for (final patch in [
      {
        'methodsOfPaymentAccepted': ['CREDIT_CARD'],
      },
      {'cancellationRules': []},
      {
        'quotation': {...offer['quotation'] as Map, 'isEstimated': true},
      },
      {
        'serviceProvider': {
          'name': 'Demo',
          'code': 'ABC',
          'settings': ['CVV_NUMBER_REQUIRED'],
        },
      },
    ]) {
      changes = patch;
      final quote = await search();
      expect(quote.restriction, isNotNull);
      await expectLater(
        service.reserve(
          quote,
          passenger,
          'fake-token',
          confirm: () async => fail('not bookable'),
        ),
        throwsFormatException,
      );
    }
    changes = {
      'end': {'locationCode': 'LHR'},
    };
    await expectLater(search(), throwsFormatException);
    changes = {};
    await expectLater(
      service.reserve(
        await search(),
        passenger,
        'fake-token',
        confirm: () async {
          now = now.add(const Duration(minutes: 5));
          return true;
        },
      ),
      throwsFormatException,
    );
    expect(submitted, 0);
    expect(journal.rows, isEmpty);
  });
  Memory receipt({bool live = true, String? cancel = 'confirmed'}) => Memory(
    subject: Subject.travel,
    title: 'Demo',
    date: now,
    allowed: false,
    body: jsonEncode({
      'live': live,
      'order': 'order-id',
      'number': 'ABC123',
      'route': route.label,
      'details': 'Demo',
      'quote': 'demo-offer',
      'cancel': cancel,
    }),
  );
  Memory trip({
    String order = 'order-id',
    String number = 'ABC123',
    LegKind kind = LegKind.transfer,
  }) {
    final leg = Leg(kind, LegState.booked, {
      transferOrderKey: order,
      '订单号': number,
      '名称': 'Demo',
      '出发地': route.from,
      '目的地': route.to,
      '开始': route.start,
      '结束': '2090-03-08 11:30',
      '开始时区': route.zone,
      '结束时区': route.zone,
      '来源': 'Demo',
      '日程': '显示',
    });
    return Reservation.revise(leg)
        .change(body: Reservation.encode([leg], {'notes': 'keep'}));
  }

  test('only exact live cancellation removes events, history and kit survive replay', () async {
    final other = [
      trip(order: 'different'),
      trip(number: 'different'),
      trip(kind: LegKind.rail),
    ];
    final store = TestStore()..rows = [...other];
    expect(await syncCancelledTransfer(store, receipt()), isFalse);
    final linked = trip();
    store.rows.add(linked);
    expect(travelEvents([Reservation.decode(linked)]), hasLength(2));
    for (final r in [
      receipt(live: false),
      receipt(cancel: null),
      receipt(cancel: 'pending'),
    ]) {
      await expectLater(syncCancelledTransfer(store, r), throwsFormatException);
      expect(store.rows.last, same(linked));
    }
    for (var i = 0; i < 2; i++) {
      expect(await syncCancelledTransfer(store, receipt()), isTrue);
      expect(store.rows.take(3), other);
      final saved = Reservation.decode(store.rows.last);
      expect(saved.history.map((s) => s.state), [
        LegState.booked,
        LegState.cancelled,
      ]);
      expect(saved.kit, {'notes': 'keep'});
      expect(travelEvents([saved]), isEmpty);
    }
  });
  test('duplicate linked trips require manual review', () async {
    final store = TestStore()..rows = [trip(), trip()];
    await expectLater(
      syncCancelledTransfer(store, receipt()),
      throwsFormatException,
    );
    expect(travelEvents(store.rows.map(Reservation.decode)), hasLength(4));
  });
  testWidgets('failed local update retries without sending another request', (
    t,
  ) async {
    journal.rows.add(receipt());
    final trips = TestStore()..rows = [trip()];
    var attempts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: TransferBookingPage(
          client: client,
          store: journal,
          onCancelled: (r) async {
            if (++attempts == 1) throw StateError('locked');
            return syncCancelledTransfer(trips, r);
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('正式 · 已退订 · ABC123'));
    await t.pumpAndSettle();
    for (final result in ['本机同步失败', '本机行程已取消']) {
      await t.tap(find.text('仅同步本机行程'));
      await t.pumpAndSettle();
      expect(find.textContaining(result), findsOneWidget);
    }
    expect(attempts, 2);
    expect(submitted, 0);
    expect(travelEvents(trips.rows.map(Reservation.decode)), isEmpty);
  });
  testWidgets(
    'background aborts live confirmation, fresh consent updates linked trip once',
    (t) async {
      mode = 'live';
      journal.rows.add(receipt(cancel: null));
      final trips = TestStore()..rows = [trip()];
      await t.pumpWidget(
        MaterialApp(
          home: TransferBookingPage(
            client: client,
            store: journal,
            onCancelled: (r) => syncCancelledTransfer(trips, r),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String name) async {
        final f = find.text(name);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('正式环境');
      await tap('正式 · 已确认 · ABC123');
      final token = find.byKey(const ValueKey('本次访问令牌'));
      for (final leave in [true, false]) {
        await t.ensureVisible(token);
        await t.enterText(token, 'fake-token');
        await tap('申请外部退订');
        expect(find.text('确认退订'), findsOneWidget);
        if (leave) {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            t.binding.handleAppLifecycleStateChanged(state);
          }
          await t.pumpAndSettle();
          expect(find.text('确认退订'), findsNothing);
          expect(t.widget<TextField>(token).controller!.text, isEmpty);
          expect(submitted, 0);
        } else {
          await tap('确认退订');
          expect(submitted, 1);
          expect(find.textContaining('本机行程已取消'), findsOneWidget);
          expect(travelEvents(trips.rows.map(Reservation.decode)), isEmpty);
        }
      }
    },
  );
  testWidgets('small phone shows fee, cancel and confirm only one test order', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: TransferBookingPage(client: client, store: journal),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String title) async {
      final f = find.text(title);
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<void> fill(Map<String, String> values) async {
      for (final e in values.entries) {
        final f = find.byKey(ValueKey(e.key));
        await t.ensureVisible(f);
        await t.enterText(f, e.value);
      }
    }

    await fill({
      '出发机场': route.from,
      '到达机场': route.to,
      '当地出发时间': route.start,
      '出发时区': route.zone,
      '本次访问令牌': 'fake-token',
    });
    await tap('查询单人接送');
    await tap('Demo · EUR 63.70');
    await fill({
      '名': passenger.first,
      '姓': passenger.last,
      '电子邮箱': passenger.email,
      '国际电话': passenger.phone,
      '旅行账户参考号': passenger.account,
    });
    await tap('核对预订');
    expect(find.textContaining('取消费 100%'), findsWidgets);
    await tap('取消');
    expect(submitted, 0);
    await tap('核对预订');
    await tap('确认测试提交');
    expect(submitted, 1);
    expect(find.text('测试 · 已确认 · ABC123'), findsOneWidget);
    expect(find.text('核对并添加到行程'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
