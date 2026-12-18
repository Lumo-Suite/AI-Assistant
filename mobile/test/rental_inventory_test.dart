import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/rental_inventory.dart';
import 'package:ai_assistant/rental_page.dart';
import 'package:ai_assistant/source_watch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Store implements MemoryStore {
  final rows = <String, Memory>{};
  @override
  Future<List<Memory>> read() async => rows.values.toList();
  @override
  Future<void> write(Memory? before, Memory? after) async {
    final id = (after ?? before!).id;
    expect(rows[id]?.revision, before?.revision);
    if (after == null) {
      rows.remove(id);
    } else {
      rows[id] = after;
    }
  }
}

void main() {
  final now = DateTime.utc(2026, 12, 18, 8);
  const city = RentalCity.paris;
  const web = 'https://getaround.com/car-rental/paris/demo-123';
  const car = {
    'vehicle_id': 'car1',
    'is_reserved': false,
    'is_disabled': false,
    'rental_uris': {'web': web},
    'vehicle_type_id': 't1',
    'pricing_plan_id': 'p1',
  };
  const model = {
    'vehicle_type_id': 't1',
    'form_factor': 'car',
    'return_constraint': 'roundtrip_station',
    'rider_capacity': 5,
    'vehicle_accessories': ['automatic'],
    'name': [
      {'language': 'en', 'text': 'Alpha'},
    ],
  };
  const plan = {
    'plan_id': 'p1',
    'currency': 'EUR',
    'price': 0,
    'per_min_pricing': [
      {'interval': 1440, 'rate': 49},
      {'interval': 60, 'rate': 7},
    ],
  };
  Uint8List feed(String key, List rows, {int age = 0, int ttl = 300}) =>
      utf8.encode(
        jsonEncode({
          'version': '3.0',
          'last_updated': now
              .subtract(Duration(seconds: age))
              .toIso8601String(),
          'ttl': ttl,
          'data': {key: rows},
        }),
      );
  RentalInventory sample({
    List vehicles = const [car],
    List types = const [model],
    List plans = const [plan],
    int age = 0,
    int ttl = 300,
  }) => parseRentals((
    city: city,
    now: now,
    bytes: [
      feed('vehicles', vehicles, age: age, ttl: ttl),
      feed('vehicle_types', types),
      feed('plans', plans),
    ],
  ));
  test('matches only available cars by type and price identifiers', () {
    final data = sample(
      vehicles: [
        car,
        {
          ...car,
          'vehicle_id': 'car2',
          'rental_uris': {
            'web': 'https://getaround.com/car-rental/paris/demo-124',
          },
          'vehicle_type_id': 't2',
          'pricing_plan_id': 'p2',
        },
      ],
      types: [
        model,
        {
          ...model,
          'vehicle_type_id': 't2',
          'vehicle_accessories': ['manual'],
          'rider_capacity': 3,
        },
      ],
      plans: [
        {
          ...plan,
          'plan_id': 'p2',
          'per_min_pricing': [
            {'interval': 1440, 'rate': 29},
          ],
        },
        plan,
      ],
    );
    expect(data.cars.map((v) => v.daily), [29, 49]);
    expect(data.filter(automatic: true).single.hourly, 7);
    expect(data.filter(seats: 4, keyword: 'alP').single.web.toString(), web);
    expect(data.filter(budget: 29).single.seats, 3);
    expect(data.filter(budget: 28), isEmpty);
  });
  test(
    'rejects invalid availability, non-provider links and ambiguous ids',
    () {
      for (final patch in [
        {'is_disabled': true},
        {'is_reserved': true},
        {'is_reserved': null},
        {'vehicle_type_id': 'other'},
        {'pricing_plan_id': 'other'},
        for (final url in [
          'https://getaround.com.evil.example/car-rental/paris/demo-123',
          'http://getaround.com/car-rental/paris/demo-123',
          '$web?next=abc',
          'https://getaround.com/car-rental/../demo-123',
        ])
          {
            'rental_uris': {'web': url},
          },
      ]) {
        expect(
          sample(
            vehicles: [
              {...car, ...patch},
            ],
          ).cars,
          isEmpty,
        );
      }
      expect(sample(vehicles: [car, car]).cars, isEmpty);
      expect(sample(types: [model, model]).cars, isEmpty);
      expect(sample(plans: [plan, plan]).cars, isEmpty);
      expect(
        sample(
          plans: [
            {...plan, 'currency': 'NOK'},
          ],
        ).cars,
        isEmpty,
      );
      expect(
        sample(
          plans: [
            {...plan, 'price': 20},
          ],
        ).cars,
        isEmpty,
      );
    },
  );
  test('validity is bounded by the oldest feed and its TTL', () {
    expect(() => sample(age: 301, ttl: 999), throwsFormatException);
    expect(() => sample(age: 30, ttl: 30), throwsFormatException);
    expect(() => sample(age: -61), throwsFormatException);
    expect(() => sample(age: 61), throwsFormatException);
    final data = sample(age: 10, ttl: 12);
    expect(data.current(now), isTrue);
    expect(data.current(now.add(const Duration(seconds: 2))), isFalse);
  });
  test('network refuses a redirect instead of following it', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'getaround.com');
      expect(request.url.path, '/gbfs/v3/paris/vehicle_status');
      expect(request.followRedirects, isFalse);
      return http.Response(
        '',
        302,
        headers: {'location': 'https://example.org/'},
      );
    });
    await expectLater(fetchRentals(client, city), throwsFormatException);
  });
  test('watches compare the same vehicle and retain past observations across failures', () async {
    final data = sample();
    final watch = SourceWatch.rental(data.cars.single, data, now);
    final row = watch.save();
    expect(row.allowed, isFalse);
    expect(watch.unread, 0);
    final restored = SourceWatch.from(row);
    expect(restored.save().id, row.id);
    restored.updateRental(data, now);
    expect(restored.history, hasLength(1));
    restored.updateRental(
      sample(
        plans: [
          {
            ...plan,
            'per_min_pricing': [
              {'interval': 1440, 'rate': 41.5},
            ],
          },
        ],
      ),
      now,
    );
    expect(restored.history.first.item.summary, contains('降价 EUR 7.50'));
    restored.updateRental(data, now);
    expect(restored.history.first.item.summary, contains('涨价 EUR 7.50'));
    restored.updateRental(sample(vehicles: []), now);
    expect(restored.history.first.item.title, contains('未见该车'));
    final again = SourceWatch.from(restored.save(row));
    again.updateRental(data, now);
    expect(again.history.first.item.summary, contains('重新出现'));
    expect(again.unread, 4);
    expect(
      () => again.updateRental(sample(age: 1), now),
      throwsFormatException,
    );
    expect(
      () => again.updateRental(
        sample(
          types: [
            {
              ...model,
              'name': [
                {'language': 'en', 'text': 'Other'},
              ],
            },
          ],
        ),
        now,
      ),
      throwsFormatException,
    );
    await again.check(MockClient((_) async => http.Response('', 503)), now);
    expect(again.failure, isNotNull);
    expect(again.daily, 49);
    expect(again.unread, 4);
  });
  test('one city download for two watches and skips paused vehicles', () async {
    final store = _Store();
    final data = sample(
      vehicles: [
        car,
        for (final n in [2, 3])
          {
            ...car,
            'vehicle_id': 'car$n',
            'rental_uris': {'web': '$web$n'},
          },
      ],
    );
    for (final vehicle in data.cars) {
      final w = SourceWatch.rental(vehicle, data, now);
      w.paused = vehicle.web.toString() == '${web}3';
      await store.write(null, w.save());
    }
    final calls = <String>[];
    final ok = await checkSources(
      store: store,
      clock: now.add(const Duration(hours: 1)),
      openClient: () => MockClient((req) async {
        final endpoint = req.url.pathSegments.last;
        calls.add(endpoint);
        final body = switch (endpoint) {
          'vehicle_status' => feed('vehicles', [car], age: -3600),
          'vehicle_types' => feed('vehicle_types', [model], age: -3600),
          'system_pricing_plans' => feed('plans', [plan], age: -3600),
          _ => throw StateError(endpoint),
        };
        return http.Response.bytes(body, 200);
      }),
    );
    expect(ok, isTrue);
    expect(calls, ['vehicle_status', 'vehicle_types', 'system_pricing_plans']);
    final watches = (await store.read()).map(SourceWatch.from);
    expect(watches.singleWhere((w) => w.paused).success, now);
    expect(watches.singleWhere((w) => w.unread == 1).url.toString(), '${web}2');
  });
  testWidgets('phone asks before saving and provides pause and delete', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = _Store();
    var schedules = 0;
    await t.pumpWidget(
      MaterialApp(
        home: RentalPage(
          store: store,
          clock: () => now,
          load: (_) async => sample(),
          schedule: () async {
            schedules++;
          },
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('查询车辆'));
    await tap(find.byTooltip('监测这辆车'));
    await tap(find.text('取消'));
    expect(store.rows, isEmpty);
    for (var n = 0; n < 2; n++) {
      await tap(find.byTooltip('监测这辆车'));
      await tap(find.text('开始监测'));
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    }
    expect(schedules, 1);
    expect(store.rows, hasLength(1));
    await tap(find.byTooltip('租车监测'));
    await tap(find.text('巴黎 · Alpha'));
    await tap(find.byTooltip('暂停监测'));
    expect(store.rows.values.single.archived, isTrue);
    await tap(find.byTooltip('删除来源'));
    await tap(find.text('删除'));
    expect(store.rows, isEmpty);
    expect(schedules, 3);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'small phone expires offers but preserves manual confirmation entry',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var clock = now;
      Uri? opened;
      OrderDraft? result;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.push<OrderDraft>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => RentalPage(
                        clock: () => clock,
                        load: (_) async => sample(),
                        open: (u) async {
                          opened = u;
                          return true;
                        },
                      ),
                    ),
                  );
                },
                child: const Text('测试入口'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        final f = find.text(text);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('测试入口');
      await tap('查询车辆');
      await tap('仅自动挡');
      expect(find.text('Alpha'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, '29');
      await t.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      await t.enterText(find.byType(TextField).first, '50');
      await t.pumpAndSettle();
      await tap('Alpha');
      expect(opened.toString(), web);
      expect(result, isNull);
      clock = clock.add(const Duration(minutes: 5));
      await t.pump(const Duration(minutes: 5));
      await t.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      expect(find.textContaining('已过期'), findsOneWidget);
      await tap('登记已确认的租车订单');
      expect(result!.kind, LegKind.rental);
      expect(result!.fields['订单号'], isNull);
      expect(result!.fields['来源'], web);
      expect(result!.warning, contains('确认单'));
      expect(t.takeException(), isNull);
    },
  );
}
