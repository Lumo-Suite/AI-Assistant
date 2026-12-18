import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/hotel_booking.dart';
import 'package:ai_assistant/hotel_booking_page.dart';
import 'package:ai_assistant/itinerary.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final stay = HotelStay('PAR', '2090-06-02', '2090-06-04', 'Europe/Paris');
  final guests = [
    HotelGuest('Alex', 'Sample', 'alex@example.org', '+33123456789'),
  ];
  const hotel = {
    'name': 'Hotel Alpha',
    'hotelId': 'ADPAR001',
    'timeZoneName': 'Europe/Paris',
  };
  const price = {'currency': 'EUR', 'total': '201.90'};
  const policies = {
    'paymentType': 'HOLDTIME',
    'holdTime': {'deadline': '2090-06-02T18:00:00'},
    'cancellations': [
      {'deadline': '2090-06-01T14:00:00+02:00', 'percentage': '50'},
    ],
    'checkInOut': {'checkIn': '15:00:00', 'checkOut': '11:00:00'},
  };
  final offer = {
    'id': 'OFFER1',
    'roomQuantity': '1',
    'checkInDate': stay.arrival,
    'checkOutDate': stay.departure,
    'guests': {'adults': 1},
    'rateCode': 'RAC',
    'room': {'type': 'ROH'},
    'policies': policies,
    'price': price,
  };
  late TestStore journal;
  late HotelBooking service;
  late MockClient client;
  late int posted;
  late String change;
  late bool live;
  late DateTime clock;
  late Map<String, dynamic> overrides;
  setUp(() {
    clock = DateTime.utc(2026, 12, 18);
    posted = 0;
    change = '';
    live = false;
    overrides = {};
    journal = TestStore();
    client = MockClient((request) async {
      expect(
        request.url.host,
        live ? 'api.amadeus.com' : 'test.api.amadeus.com',
      );
      expect(request.headers['Authorization'], 'Bearer fixture');
      expect(request.followRedirects, isFalse);
      final path = request.url.path;
      http.Response result(dynamic data, [int status = 200]) =>
          http.Response(jsonEncode({'data': data}), status);
      if (path == '/v1/reference-data/locations/hotels/by-city') {
        expect(request.url.queryParameters['cityCode'], 'PAR');
        return result([
          hotel,
          {...hotel, 'hotelId': 'BADCODE'},
          {...hotel, 'hotelId': 'ZZPAR001', 'timeZoneName': 'Europe/London'},
        ]);
      }
      if (request.method == 'GET') {
        final checking = path.endsWith('/OFFER1');
        final data = {
          'type': 'hotel-offers',
          'available': change != 'closed',
          'hotel': hotel,
          'offers': [
            {
              ...offer,
              ...overrides,
              if (checking && change == 'price')
                'price': {...price, 'total': '220.00'},
              if (checking && change == 'policy')
                'policies': {
                  ...policies,
                  'cancellations': [
                    {'type': 'FULL_STAY'},
                  ],
                },
              if (checking && change == 'guest') 'guests': {'adults': 2},
              if (checking && change == 'order')
                'price': {'total': '201.90', 'currency': 'EUR'},
            },
            if (change == 'sort') ...[
              {
                ...offer,
                'id': 'LOW',
                'price': {...price, 'total': '50'},
              },
              {
                ...offer,
                'id': 'OTHER',
                'price': {'currency': 'USD', 'total': '10'},
              },
            ],
          ],
        };
        if (checking) {
          expect(path, '/v3/shopping/hotel-offers/OFFER1');
          return result(data);
        }
        expect(path, '/v3/shopping/hotel-offers');
        final query = request.url.queryParameters;
        expect(query['hotelIds'], 'ADPAR001');
        expect(query['checkInDate'], stay.arrival);
        expect(query['checkOutDate'], stay.departure);
        expect(query['adults'], '1');
        return result([data]);
      }
      expect(request.method, 'POST');
      expect(path, '/v2/booking/hotel-orders');
      final payload = jsonDecode(request.body)['data'];
      expect(payload['payment'], isNull);
      expect(
        payload['roomAssociations']
            .single['guestReferences']
            .single['guestReference'],
        '1',
      );
      expect(payload['guests'].single['tid'], 1);
      expect(jsonDecode(journal.rows.single.body)['number'], isNull);
      posted++;
      if (change == 'timeout') throw TimeoutException('lost reply');
      return result({
        'type': 'hotel-order',
        'id': 'ORDER1',
        'hotelBookings': [
          {
            'bookingStatus': change == 'pending' ? 'PENDING' : 'CONFIRMED',
            'roomAssociations': payload['roomAssociations'],
            'hotel': {...hotel, if (change == 'hotel') 'hotelId': 'WRONG001'},
            'hotelOffer': {
              ...offer,
              'roomQuantity': 1,
              if (change == 'amount') 'price': {...price, 'total': '230'},
              if (change == 'rules')
                'policies': {
                  ...policies,
                  'cancellations': [
                    {'type': 'FULL_STAY'},
                  ],
                },
            },
            'hotelProviderInformation': [
              {'confirmationNumber': 'ABC123'},
            ],
          },
        ],
      }, 201);
    });
    service = HotelBooking(client, journal, clock: () => clock);
  });
  Future<List<HotelRate>> search() =>
      service.search(stay, {'ADPAR001'}, 'fixture');
  Future<HotelRate> quote() async => (await search()).single;
  Future<bool> yes(HotelRate rate) async => true;
  const agent = 'agent@example.org';
  test(
    'city codes, dates, closed hotels and separate currency groups',
    () async {
      expect(stay.nights, 2);
      expect(
        () => HotelStay('PAR', '2090-02-29', '2090-03-04', 'Europe/Paris'),
        throwsFormatException,
      );
      expect(
        () => HotelStay('PAR', stay.departure, stay.arrival, stay.zone),
        throwsFormatException,
      );
      expect(await service.hotels(stay, 'fixture'), {
        'ADPAR001': 'Hotel Alpha',
      });
      change = 'closed';
      expect(await search(), isEmpty);
      change = 'sort';
      expect((await search()).map((r) => r.price), [
        'EUR 50',
        'EUR 201.90',
        'USD 10',
      ]);
    },
  );
  test('card, unclear rules and extra charges block checkout', () async {
    for (final patch in [
      {
        'policies': {...policies, 'paymentType': 'GUARANTEE'},
      },
      {
        'policies': {...policies, 'cancellations': []},
      },
      {
        'price': {
          ...price,
          'taxes': [
            {'code': 'VAT', 'included': false, 'amount': '12'},
          ],
        },
      },
    ]) {
      overrides = patch;
      final item = await quote();
      expect(item.restriction, isNotNull);
      await expectLater(
        service.reserve(item, guests, agent, 'fixture', confirm: yes),
        throwsFormatException,
      );
    }
    expect(posted, 0);
  });
  for (final failure in ['price', 'policy', 'guest']) {
    test('reprice $failure never reaches consent', () async {
      change = failure;
      await expectLater(
        service.reserve(
          await quote(),
          guests,
          agent,
          'fixture',
          confirm: (_) async => fail('changed'),
        ),
        throwsFormatException,
      );
      expect(posted, 0);
      expect(journal.rows, isEmpty);
    });
  }
  test('refusal and expiry consume no external order', () async {
    expect(
      await service.reserve(
        await quote(),
        guests,
        agent,
        'fixture',
        confirm: (_) async => false,
      ),
      isNull,
    );
    await expectLater(
      service.reserve(
        await quote(),
        guests,
        agent,
        'fixture',
        confirm: (_) async {
          clock = clock.add(const Duration(minutes: 5));
          return true;
        },
      ),
      throwsFormatException,
    );
    expect(posted, 0);
    expect(journal.rows, isEmpty);
  });
  test('reordered response keys retain the same price and policy', () async {
    change = 'order';
    await service.reserve(
      await quote(),
      guests,
      agent,
      'fixture',
      confirm: yes,
    );
    expect(posted, 1);
  });
  test(
    'legacy deposit with a single cancellation is visible but cannot be booked',
    () async {
      overrides = {
        'policies': {
          'paymentType': 'deposit',
          'cancellation': {
            'type': 'FULL_STAY',
            'description': {'text': 'NON-REFUNDABLE RATE'},
          },
        },
      };
      final item = await quote();
      expect(item.details, contains('取消费 全额'));
      expect(item.details, contains('需订金'));
      expect(item.bookable(clock), isFalse);
    },
  );
  for (final failure in ['timeout', 'hotel', 'pending', 'amount', 'rules']) {
    test(
      'uncertain $failure prevents duplicate order after reopening',
      () async {
        change = failure;
        await expectLater(
          service.reserve(
            await quote(),
            guests,
            agent,
            'fixture',
            confirm: yes,
          ),
          throwsFormatException,
        );
        expect(() => hotelDraft(journal.rows.single), throwsFormatException);
        service = HotelBooking(client, journal, clock: () => clock);
        await expectLater(
          service.reserve(
            await quote(),
            guests,
            agent,
            'fixture',
            confirm: yes,
          ),
          throwsFormatException,
        );
        expect(posted, 1);
      },
    );
  }
  test(
    'verified live receipt creates hotel draft, no token or guest stored',
    () async {
      live = true;
      service = HotelBooking(client, journal, clock: () => clock, live: true);
      final receipt = (await service.reserve(
        await quote(),
        guests,
        agent,
        'fixture',
        confirm: yes,
      ))!;
      final draft = hotelDraft(receipt);
      expect(draft.kind, LegKind.hotel);
      expect(draft.fields['订单号'], 'ABC123');
      expect(draft.fields['开始'], '2090-06-02 15:00');
      expect(draft.fields['结束'], '2090-06-04 11:00');
      expect(receipt.allowed, isFalse);
      for (final secret in [
        'fixture',
        guests.first.email,
        agent,
        guests.first.phone,
        'Alex',
      ]) {
        expect(jsonEncode(receipt), isNot(contains(secret)));
      }
      expect(posted, 1);
    },
  );
  testWidgets(
    'small phone searches, checks price and confirms one sandbox booking',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: HotelBookingPage(client: client, store: journal),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> fill(Map<String, String> values) async {
        for (final entry in values.entries) {
          final field = find.byKey(ValueKey(entry.key));
          await t.ensureVisible(field);
          await t.enterText(field, entry.value);
        }
      }

      await fill({
        '城市三字码': 'PAR',
        '酒店时区': stay.zone,
        '入住日期': stay.arrival,
        '退房日期': stay.departure,
        '本次访问令牌': 'fixture',
      });
      await tap('查询酒店');
      await tap('Hotel Alpha');
      await tap('查询房价 · 已选 1/20');
      await tap('Hotel Alpha');
      await tap('填写住客');
      await fill({
        '名 1': 'Alex',
        '姓 1': 'Sample',
        '邮箱 1': guests.first.email,
        '国际电话 1': guests.first.phone,
        '旅行代理联系邮箱': agent,
      });
      await tap('复价并核对预订');
      expect(find.textContaining('取消费 50%'), findsWidgets);
      await tap('确认测试提交');
      expect(posted, 1);
      expect(find.text('测试 · 已确认 · ABC123'), findsOneWidget);
      expect(() => hotelDraft(journal.rows.single), throwsFormatException);
      expect(t.takeException(), isNull);
    },
  );
}
