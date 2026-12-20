import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/family_tasks.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/parcel_mail.dart';
import 'package:ai_assistant/purchase_terms.dart';
import 'package:ai_assistant/life_history.dart';
import 'package:ai_assistant/brief.dart' show dueRecords;
import 'package:crypto/crypto.dart';
import 'package:ai_assistant/brief_controls.dart';
import 'package:ai_assistant/airport_board.dart';
import 'package:ai_assistant/flight_link.dart';
import 'package:ai_assistant/morning.dart';
import 'package:ai_assistant/travel_weather.dart';
import 'package:ai_assistant/border_guide.dart';
import 'package:ai_assistant/travel_kit.dart';
import 'package:ai_assistant/transfer_booking.dart';
import 'package:ai_assistant/hotel_booking.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/lab_report.dart';
import 'package:ai_assistant/office.dart';
import 'package:ai_assistant/office_export.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:ai_assistant/source_watch.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Notion import rechecks page identity and revision at commit', (
    t,
  ) async {
    final name = 'test.notion.${DateTime.now().microsecondsSinceEpoch}';
    final path = '${await getDatabasesPath()}/$name.db';
    final store = DeviceMemoryStore(name: name);
    final other = DeviceMemoryStore(name: name);
    const id = '0123456789abcdef0123456789abcdef';
    Memory page(String source) => Memory(
      subject: Subject.web,
      title: '评审',
      body: '本机版本',
      date: DateTime.now(),
      source: source,
      allowed: false,
    );
    final first = page('https://www.notion.so/$id');
    final duplicate = page(
      'https://team.notion.site/Notes-${id.toUpperCase()}?pvs=1',
    );
    try {
      await store.importNotion(null, first);
      await expectLater(
        other.importNotion(null, duplicate),
        throwsFormatException,
      );
      final local = first.change(title: '新标题', allowed: true);
      await other.write(first, local);
      await expectLater(
        store.importNotion(first, first.change(body: '过期正文')),
        throwsFormatException,
      );
      expect((await store.read()).single.title, '新标题');
      final updated = local.change(body: '已核对正文', allowed: false);
      await store.importNotion(local, updated);
      final saved = (await other.read()).single;
      expect(saved.id, first.id);
      expect(saved.body, '已核对正文');
      expect(saved.searchable, isFalse);
      expect(library(memories: [saved], entries: []), isEmpty);
    } finally {
      await deleteDatabase(path);
      await const FlutterSecureStorage().delete(key: name);
    }
  });
  testWidgets(
    'bilingual entry guidance reopens encrypted and is removed with its trip',
    (t) async {
      final name = 'test.guide.${DateTime.now().microsecondsSinceEpoch}';
      final path = '${await getDatabasesPath()}/$name.db';
      final store = DeviceMemoryStore(name: name);
      final order = Reservation.decode(
        Reservation.revise(
          Leg(LegKind.hotel, LegState.booked, {
            '订单号': 'TEST-123',
            '名称': '酒店',
            '来源': '测试',
            '出发地': '东京',
            '开始': '2027-12-19 15:00',
            '结束': '2027-12-21 11:00',
            '开始时区': 'Asia/Tokyo',
            '结束时区': 'Asia/Tokyo',
          }),
        ),
      );
      final kit = TravelKit.decode(order);
      final url = borderSources['JP']!.values.first;
      const source = 'Check your passport.';
      const chinese = '请核对护照。';
      kit.guides[url] = BorderGuide(url, null, DateTime.now(), [
        source,
      ]).translated([chinese]);
      try {
        await store.write(null, kit.save(order));
        final db = await openDatabase(path);
        final payload =
            (await db.query('records')).single['payload'] as List<int>;
        final raw = utf8.decode(payload, allowMalformed: true);
        expect(raw, isNot(contains(source)));
        expect(raw, isNot(contains(chinese)));
        await db.close();
        final reopened = DeviceMemoryStore(name: name);
        final row = (await reopened.read()).single;
        final guide = TravelKit.decode(Reservation.decode(row)).guides[url]!;
        expect(guide.paragraphs.single, source);
        expect(guide.chinese!.single, chinese);
        await reopened.write(row, null);
        expect(await store.read(), isEmpty);
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage().delete(key: name);
      }
    },
  );
  testWidgets(
    'concurrent hotel orders and lost confirmation leave one encrypted pending receipt',
    (tester) async {
      final name = 'test.hotel.${DateTime.now().microsecondsSinceEpoch}';
      final path = '${await getDatabasesPath()}/$name.db';
      final stay = HotelStay('PAR', '2090-06-02', '2090-06-04', 'Europe/Paris');
      final guest = HotelGuest(
        'Alex',
        'Sample',
        'alex@example.org',
        '+33123456789',
      );
      final result = {
        'available': true,
        'hotel': {'hotelId': 'ADPAR001', 'name': 'Hotel Alpha'},
        'offers': [
          {
            'id': 'OFFER1',
            'room': {'type': 'ROH'},
            'checkInDate': stay.arrival,
            'checkOutDate': stay.departure,
            'guests': {'adults': 1},
            'price': {'currency': 'EUR', 'total': '201.90'},
            'policies': {
              'paymentType': 'HOLDTIME',
              'holdTime': {'deadline': '2090-06-02T18:00:00'},
              'cancellations': [
                {'type': 'FULL_STAY'},
              ],
            },
          },
        ],
      };
      var sent = 0;
      final client = MockClient((request) async {
        expect(request.url.host, 'test.api.amadeus.com');
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'data': request.url.path.endsWith('OFFER1') ? result : [result],
            }),
            200,
          );
        }
        sent++;
        throw const SocketException('lost reply');
      });
      Future<void> checkout() async {
        final api = HotelBooking(client, DeviceMemoryStore(name: name));
        final rate = (await api.search(stay, {
          'ADPAR001',
        }, 'demo-token')).single;
        try {
          await api.reserve(
            rate,
            [guest],
            'agent@example.org',
            'demo-token',
            confirm: (_) async => true,
          );
          fail('expected unconfirmed order');
        } on FormatException catch (e) {
          expect(e.message, anyOf(contains('结果待核实'), contains('已有提交记录')));
        } on DatabaseException catch (e) {
          expect(e.isUniqueConstraintError(), isTrue);
        }
      }

      try {
        await Future.wait([checkout(), checkout()]);
        expect(sent, 1);
        final db = await openDatabase(path);
        final raw = (await db.query('records')).single;
        expect(
          utf8.decode(raw['payload'] as List<int>, allowMalformed: true),
          isNot(contains('OFFER1')),
        );
        await db.close();
        await checkout();
        expect(sent, 1);
        final record = (await DeviceMemoryStore(name: name).read()).single;
        expect(record.allowed, isFalse);
        expect(() => hotelDraft(record), throwsFormatException);
        for (final secret in [
          'demo-token',
          guest.phone,
          guest.email,
          'agent@example.org',
        ]) {
          expect(jsonEncode(record), isNot(contains(secret)));
        }
      } finally {
        client.close();
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets(
    'confirmed transfer cancellation persists on reopen without duplicate history',
    (tester) async {
      final name = 'test.cancel.${DateTime.now().microsecondsSinceEpoch}';
      final path = '${await getDatabasesPath()}/$name.db';
      final leg = Leg(LegKind.transfer, LegState.booked, {
        transferOrderKey: 'demo-id',
        '订单号': 'ABC123',
        '出发地': 'CDG',
        '目的地': 'ORY',
        '开始': '2090-03-08 10:30',
        '结束': '2090-03-08 11:30',
        '开始时区': 'Europe/Paris',
        '结束时区': 'Europe/Paris',
        '名称': 'Demo',
        '来源': 'demo',
        '日程': '显示',
      });
      final original = Reservation.revise(leg)
          .change(body: Reservation.encode([leg], {'notes': 'keep'}));
      final receipt = original.change(
        body: jsonEncode({
          'live': true,
          'cancel': 'confirmed',
          'order': 'demo-id',
          'number': 'ABC123',
        }),
      );
      try {
        await DeviceMemoryStore(name: name).write(null, original);
        for (var i = 0; i < 2; i++) {
          expect(
            await syncCancelledTransfer(DeviceMemoryStore(name: name), receipt),
            isTrue,
          );
          final db = await openDatabase(path);
          await db.close();
          final saved = Reservation.decode(
            (await DeviceMemoryStore(name: name).read()).single,
          );
          expect(saved.history.map((s) => s.state), [
            LegState.booked,
            LegState.cancelled,
          ]);
          expect(saved.kit, {'notes': 'keep'});
          expect(travelEvents([saved]), isEmpty);
        }
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets(
    'one private transfer submission survives lost reply and concurrent checkout',
    (tester) async {
      final name = 'test.transfer.${DateTime.now().microsecondsSinceEpoch}';
      final path = '${await getDatabasesPath()}/$name.db';
      final route = TransferRoute(
        'CDG',
        'ORY',
        '2090-03-08 10:30',
        'Europe/Paris',
      );
      final passenger = TransferPassenger(
        'Demo',
        'Person',
        'demo@example.org',
        '+33123456789',
        'demo-acct',
      );
      var sent = 0;
      final client = MockClient((req) async {
        expect(req.url.host, 'test.api.amadeus.com');
        if (req.url.path.endsWith('transfer-offers')) {
          return http.Response(
            jsonEncode({
              'data': [
                {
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
                },
              ],
            }),
            200,
          );
        }
        sent++;
        throw const SocketException('lost reply');
      });
      Future<void> checkout() async {
        final api = TransferBooking(client, DeviceMemoryStore(name: name));
        final offer = (await api.search(route, 'demo-token')).single;
        try {
          await api.reserve(
            offer,
            passenger,
            'demo-token',
            confirm: () async => true,
          );
          fail('expected unconfirmed order');
        } on FormatException catch (e) {
          expect(e.message, anyOf(contains('结果待核实'), contains('已有提交记录')));
        } on DatabaseException catch (e) {
          expect(e.isUniqueConstraintError(), isTrue);
        }
      }

      try {
        await Future.wait([checkout(), checkout()]);
        expect(sent, 1);
        final db = await openDatabase(path);
        final record = (await db.query('records')).single;
        expect(
          utf8.decode(record['payload'] as List<int>, allowMalformed: true),
          isNot(contains('demo-offer')),
        );
        await db.close();
        await checkout();
        expect(sent, 1);
        final saved = (await DeviceMemoryStore(name: name).read()).single;
        expect(saved.allowed, isFalse);
        expect(jsonDecode(saved.body)['number'], isNull);
        for (final secret in [
          'demo-token',
          'demo-acct',
          passenger.email,
          passenger.phone,
        ]) {
          expect(jsonEncode(saved), isNot(contains(secret)));
        }
      } finally {
        client.close();
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets('parcel updates retain encrypted receipt, warranty and refund', (
    tester,
  ) async {
    final name = 'test.parcel.${DateTime.now().microsecondsSinceEpoch}';
    final db = DeviceMemoryStore(name: name);
    final path = '${await getDatabasesPath()}/$name.db';
    final date = DateTime(2026, 12, 18);
    ParcelUpdate update(int uid, String status) => ParcelUpdate.parse(
      'box@example.invalid',
      InboxMessage('1:$uid', 'store@example.invalid', '快递', '运单', date),
      '物流单号：SF123456789\n物流状态：$status',
    );
    final first = update(1, '已发货').merge(null);
    final bytes = await exportDocument(first, 'pdf');
    final proof = privateOriginal(bytes);
    final order = Memory(
      id: first.id,
      subject: Subject.parcel,
      title: '相机',
      body: first.body,
      date: date,
      allowed: false,
      digest: proof.digest,
      fileName: proof.fileName,
      activities: [
        Activity(ActivityKind.buy, date, '订单', cents: 10000),
        ...first.activities,
      ],
    );
    try {
      await db.write(null, first);
      final current = first.change(title: '相机');
      await db.write(first, current);
      await expectLater(
        db.attach(order, bytes, before: first),
        throwsFormatException,
      );
      expect((await (await openDatabase(path)).query('originals')), isEmpty);
      await db.attach(order, bytes, before: current);
      final received = update(2, '已签收').merge(order);
      final done = received.change(
        deadlines: purchaseTerms(received.activities.last, '7', '12', true),
        activities: [
          ...received.activities,
          Activity(ActivityKind.refund, date, '差价', cents: 1000),
        ],
      );
      await db.write(order, done);
      await (await openDatabase(path)).close();
      final reopened = DeviceMemoryStore(name: name);
      final row = (await reopened.read()).single;
      expect(row.deadlines.first.due, DateTime(2026, 12, 24));
      expect(row.deadlines.last.due, DateTime(2027, 12, 18));
      expect(History(row.activities).refunded, 1000);
      expect(await reopened.original(row), bytes);
      expect(row.searchable, isFalse);
    } finally {
      await deleteDatabase(path);
      await const FlutterSecureStorage(
        iOptions: IOSOptions(
          accessibility: KeychainAccessibility.unlocked_this_device,
        ),
      ).delete(key: name);
    }
  });
  testWidgets('family tasks, gift and pet history survive encrypted reopen', (
    tester,
  ) async {
    final name = 'test.family.${DateTime.now().microsecondsSinceEpoch}';
    final db = DeviceMemoryStore(name: name);
    final path = '${await getDatabasesPath()}/$name.db';
    final date = DateTime(2026, 12, 18);
    final household = Memory(
      subject: Subject.family,
      title: '周末',
      body: '家庭计划',
      date: date,
      activities: [Activity(ActivityKind.gift, date, '送礼记录')],
      deadlines: [
        Deadline(
          '聚餐',
          date,
          assignee: '小明',
          task: FamilyTask.anniversary,
          period: RepeatPeriod.yearly,
        ),
        Deadline('饮料', date, assignee: '小红', task: FamilyTask.shopping),
      ],
    );
    final pet = Memory(
      subject: Subject.pet,
      title: '照护',
      body: '用品',
      date: date,
      activities: [
        for (final k in [
          ActivityKind.vaccine,
          ActivityKind.deworm,
          ActivityKind.checkup,
          ActivityKind.supplies,
        ])
          Activity(k, date, k.label),
      ],
      deadlines: [
        Deadline('补货', date, assignee: '小红', task: FamilyTask.supplies),
      ],
    );
    try {
      await db.write(null, household);
      await db.write(null, pet);
      await (await openDatabase(path)).close();
      final other = DeviceMemoryStore(name: name);
      final data = await other.read();
      expect(familyRows(data), hasLength(3));
      expect(data.singleWhere((r) => r.id == pet.id).activities, hasLength(4));
      final current = data.singleWhere((r) => r.id == household.id);
      expect(current.activities.single.kind, ActivityKind.gift);
      await other.write(
        current,
        current.change(
          deadlines: [
            current.deadlines.first.finish(date),
            current.deadlines.last.defer(DateTime(2026, 12, 19)),
          ],
        ),
      );
      final updated = await other.read();
      expect(dueRecords(updated, date).single.item.label, '宠物用品 · 补货 · 小红');
      expect(familyRows(updated).last.item.label, '纪念日 · 聚餐 · 小明');
      expect(familyRows(updated).last.item.due, DateTime(2027, 12, 18));
    } finally {
      await deleteDatabase(path);
      await const FlutterSecureStorage(
        iOptions: IOSOptions(
          accessibility: KeychainAccessibility.unlocked_this_device,
        ),
      ).delete(key: name);
    }
  });
  testWidgets(
    'native notification permission probe and pending list are read only',
    (tester) async {
      await DailyAlert.start();
      final before = await DailyAlert.allowed();
      final pending = await DailyAlert.plugin.pendingNotificationRequests();
      expect(await DailyAlert.allowed(), before);
      for (final item in pending.where((v) => DailyAlert.isCare(v.id))) {
        expect(item.body, '有计划到期，请打开消息中心查看');
        expect(DailyAlert.opensBrief(item.id), isTrue);
      }
    },
  );
  testWidgets(
    'private policy PDF, claim records and deadline-only consent survive reopen',
    (tester) async {
      final name = 'test.insurance.${DateTime.now().microsecondsSinceEpoch}';
      final db = DeviceMemoryStore(name: name);
      final path = '${await getDatabasesPath()}/$name.db';
      final date = DateTime(2026, 12, 18);
      final bytes = await exportDocument(
        Memory(
          subject: Subject.document,
          title: '保险测试',
          body: 'private policy test',
          date: date,
        ),
        'pdf',
      );
      final policy = privateOriginal(bytes).change(
        subject: Subject.insurance,
        reminderOnly: true,
        deadlines: [Deadline('理赔截止', date)],
        activities: [
          Activity(ActivityKind.insurance, date, '登记投保'),
          Activity(ActivityKind.claim, date, '提交凭证'),
          Activity(ActivityKind.payout, date, '回款记录', cents: 10000),
        ],
      );
      try {
        await db.attach(policy, bytes);
        await expectLater(
          db.attach(privateOriginal(bytes), bytes),
          throwsFormatException,
        );
        final sql = await openDatabase(path);
        await sql.close();
        final other = DeviceMemoryStore(name: name);
        final reopened = (await other.read()).single;
        expect(reopened.body, isNot(contains('private policy')));
        expect(reopened.activities.last.cents, 10000);
        expect(library(memories: [reopened], entries: []), isEmpty);
        expect(dueRecords([reopened], date).single.record.reminderOnly, isTrue);
        expect(await other.original(reopened), bytes);
        final archived = reopened.change(archived: true);
        await other.write(reopened, archived);
        expect(dueRecords(await db.read(), date), isEmpty);
        await db.write(archived, null);
        expect(await other.read(), isEmpty);
        expect(await (await openDatabase(path)).query('originals'), isEmpty);
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets(
    'housing receipt, vehicle service and rescheduled deadlines survive reopen',
    (tester) async {
      final name = 'test.housing.${DateTime.now().microsecondsSinceEpoch}';
      final db = DeviceMemoryStore(name: name);
      final path = '${await getDatabasesPath()}/$name.db';
      final today = DateTime(2026, 12, 18);
      final later = DateTime(2027, 1, 18);
      final receipt = utf8.encode('private receipt #0541');
      final rent = Memory(
        subject: Subject.housing,
        title: '房租',
        body: '测试合同',
        date: today,
        fileName: 'receipt.txt',
        digest: sha256.convert(receipt).toString(),
        deadlines: [Deadline('合同续签', today)],
        activities: [
          Activity(
            ActivityKind.rent,
            today,
            'private receipt',
            cents: 10000,
            paymentId: 'rent1',
          ),
          Activity(
            ActivityKind.verification,
            today,
            '回单',
            cents: 4000,
            paymentId: 'rent1',
          ),
          Activity(ActivityKind.renewed, today, '续签'),
        ],
      );
      final car = Memory(
        subject: Subject.vehicle,
        title: '用车',
        body: '测试车辆',
        date: today,
        activities: [
          Activity(ActivityKind.maintenance, today, '保养', cents: 50000),
        ],
        deadlines: [Deadline('年检', today)],
      );
      try {
        await db.attach(rent, receipt);
        await db.write(null, car);
        expect(dueRecords(await db.read(), today), hasLength(2));
        final next = rent.change(deadlines: [Deadline('合同续签', later)]);
        await db.write(rent, next);
        await expectLater(db.write(rent, null), throwsFormatException);
        final sql = await openDatabase(path);
        for (final table in ['records', 'originals']) {
          for (final row in await sql.query(table)) {
            expect(
              utf8.decode(row['payload'] as List<int>, allowMalformed: true),
              isNot(contains('private receipt')),
            );
          }
        }
        await sql.close();
        final reopened = DeviceMemoryStore(name: name);
        final records = await reopened.read();
        expect(dueRecords(records, today).single.item.action, '年检');
        final current = records.singleWhere((r) => r.id == rent.id);
        expect(History(current.activities).balances['rent1'], 6000);
        expect(await reopened.original(current), receipt);
        expect(dueRecords([current], later).single.item.due, later);
        await reopened.write(next, null);
        await reopened.write(car, null);
        expect(await reopened.read(), isEmpty);
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets('brief hide persists only an encrypted digest and restores', (
    tester,
  ) async {
    const name = 'assistant.test.brief.visibility.v1';
    final store = DeviceMemoryStore(name: name);
    final item = BriefItem(
      '预算',
      'test-version',
      'test-draft',
      () async => true,
    );
    final now = DateTime.now();
    await BriefVisibility(store).set(item, BriefChoice.hour, now);
    final reopened = BriefVisibility(DeviceMemoryStore(name: name));
    try {
      await reopened.load(now);
      expect(reopened.quiet(item, now), isTrue);
      final row = (await store.read()).single;
      expect(row.body, contains(item.key));
      expect(row.body, isNot(contains('test-')));
      final db = await openDatabase('${await getDatabasesPath()}/$name.db');
      final bytes = (await db.query('records')).single['payload'] as List<int>;
      expect(
        utf8.decode(bytes, allowMalformed: true),
        isNot(contains(item.key)),
      );
    } finally {
      await reopened.set(item, BriefChoice.restore, now);
    }
    expect(await store.read(), isEmpty);
  });
  testWidgets(
    'commute stays encrypted, survives reopening and can be removed',
    (tester) async {
      const name = 'assistant.test.morning.v1';
      final store = DeviceMemoryStore(name: name);
      final data = Morning(
        const City('东京', '日本', 'JP', '', 'Asia/Tokyo', 35, 139),
        commute: Commute('test-office-apple', 540, 30, 10, {1, 2}),
      );
      final row = data.encode(null);
      await store.write(null, row);
      try {
        final restored = Morning.decode(
          (await DeviceMemoryStore(name: name).read()).single,
        );
        expect(restored.commute!.destination, data.commute!.destination);
        final db = await openDatabase('${await getDatabasesPath()}/$name.db');
        final record = (await db.query('records')).single;
        expect(
          utf8.decode(record['payload'] as List<int>, allowMalformed: true),
          isNot(contains('test-office-apple')),
        );
      } finally {
        await store.write(row, null);
      }
      expect(await store.read(), isEmpty);
      final linked = Morning(
        const City('香港', '中国', 'HK', '', 'Asia/Hong_Kong', 22, 114),
        commute: Commute(
          'test-office-hk',
          540,
          30,
          10,
          {1, 5},
          road: ('H11', 'CH'),
          usual: 8,
        ),
      ).encode(null);
      await store.write(null, linked);
      try {
        final db = await openDatabase('${await getDatabasesPath()}/$name.db');
        final record = (await db.query('records')).single;
        expect(
          utf8.decode(record['payload'] as List<int>, allowMalformed: true),
          isNot(contains('test-office-hk')),
        );
        await db.close();
        final recovered = Morning.decode(
          (await DeviceMemoryStore(name: name).read()).single,
        );
        expect(recovered.commute!.road, ('H11', 'CH'));
        expect(recovered.commute!.usual, 8);
      } finally {
        await store.write(linked, null);
      }
      expect(await store.read(), isEmpty);
    },
  );
  testWidgets('Apple calendar callback is registered without calendar access', (
    tester,
  ) async {
    final scheme = await const MethodChannel('assistant/office')
        .invokeMethod<String>('googleCalendarScheme');
    expect(
      scheme,
      matches(
        r'^com\.googleusercontent\.apps\.(unconfigured|[0-9]+-[a-zA-Z0-9_-]+)$',
      ),
    );
  }, skip: !Platform.isIOS && !Platform.isMacOS);
  testWidgets('calendar channel reports permission without requesting it', (
    tester,
  ) async {
    const office = MethodChannel('assistant/office');
    final access = await office.invokeMethod<bool>('access', false);
    expect(access, isNotNull);
    if (access == false) {
      await expectLater(
        office.invokeMethod('sources'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'denied'),
        ),
      );
    }
  });
  testWidgets(
    'native translator rejects identical languages before model download',
    (tester) async {
      await expectLater(
        const MethodChannel('assistant/translation').invokeMethod('translate', {
          'source': 'en',
          'target': 'en',
          'lines': ['hello'],
        }),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            anyOf('input', 'languages', 'version'),
          ),
        ),
      );
    },
  );
  testWidgets(
    'source monitoring encrypts its own history and registers an independent periodic task',
    (tester) async {
      final db = DeviceMemoryStore.publicSources(
        suffix: '.test.${DateTime.now().microsecondsSinceEpoch}',
      );
      final path = '${await getDatabasesPath()}/${db.name}.db';
      final row = SourceWatch.create(
        Topic.policy,
        'Test Source',
        'https://example.org/rss',
        'budget',
      ).save();
      try {
        await db.write(null, row);
        await scheduleSources(store: db);
        final sql = await openDatabase(path);
        final data =
            (await sql.query('records')).single['payload'] as List<int>;
        expect(
          utf8.decode(data, allowMalformed: true),
          isNot(contains('example.org')),
        );
        await sql.close();
        final loaded = (await db.read()).single;
        expect(SourceWatch.from(loaded).keywords, ['budget']);
        expect(loaded.searchable, isFalse);
        await db.write(loaded, null);
        final monitor =
            SourceWatch.airport(
                HongKongFlight('HX236', false, 'PVG', '2026-12-18'),
                'test-flight',
              )
              ..report = FlightReport(
                DateTime.utc(2026, 12, 18),
                '08:50',
                'Est at 10:10',
                'T2',
                '207',
                '',
                'R',
              );
        await db.write(null, monitor.save());
        final restored = SourceWatch.from((await db.read()).single);
        expect(restored.airport!.number, 'HX236');
        expect(restored.report!.gate, '207');
        expect(await detachFlight(db, 'test-flight'), isTrue);
        expect(await db.read(), isEmpty);
        await scheduleSources(store: db);
      } finally {
        await (await openDatabase(path)).close();
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.first_unlock_this_device,
          ),
        ).delete(key: db.name);
      }
    },
  );
  testWidgets('health plan, report and source isolation after reopen', (
    tester,
  ) async {
    final seed = 'test.care.${DateTime.now().microsecondsSinceEpoch}';
    final stores = [
      for (final type in ['lab', 'care', 'library'])
        DeviceMemoryStore(name: '$seed.$type'),
    ];
    final date = DateTime(2026, 12, 18, 8);
    final bytes = utf8.encode('血红蛋白 132 g/L 115~150');
    final report = LabReport.create(
      owner: 'A',
      date: date,
      text: await labText('test.txt', bytes),
      file: 'test.txt',
      bytes: bytes,
    );
    final task = Care(
      CareKind.water,
      '饮水',
      '本人',
      date,
      interval: 1,
    ).complete(date).record();
    final exercise = Care(
      CareKind.exercise,
      '步行',
      '本人',
      date,
      week: ExerciseWeek(61, [1, 3, 5]),
    ).complete(date).record();
    final breaks = Care(
      CareKind.move,
      '活动',
      '本人',
      date,
      interval: 1,
      additionalMinutes: [840, 660],
    ).complete(DateTime(2026, 12, 18, 11, 5)).record();
    try {
      await stores[0].attach(report, bytes);
      await stores[1].write(null, task);
      await stores[1].write(null, exercise);
      await stores[1].write(null, breaks);
      for (final store in stores.take(2)) {
        final db = await openDatabase(
          '${await getDatabasesPath()}/${store.name}.db',
        );
        await db.close();
      }
      final item = (await stores[0].read()).single;
      expect(LabReport(item).values.single.value, 132);
      expect(await stores[0].original(item), orderedEquals(bytes));
      final plans = (await stores[1].read()).map(Care.decode).toList();
      expect(plans, hasLength(3));
      final multi = plans.singleWhere((e) => e.kind == CareKind.move);
      expect(multi.dailyMinutes, [480, 660, 840]);
      expect(multi.times, [DateTime(2026, 12, 18, 11, 5)]);
      expect(multi.next, DateTime(2026, 12, 18, 14));
      expect(
        plans.singleWhere((e) => e.kind == CareKind.water).times.single,
        date,
      );
      final recovered = plans.singleWhere((e) => e.kind == CareKind.exercise);
      expect(recovered.week!.duration(1), 21);
      expect(recovered.times.single, date);
      expect(recovered.next, DateTime(2026, 12, 21, 8));
      expect(await stores[2].read(), isEmpty);
      expect(
        library(memories: [item, task, exercise, breaks], entries: []),
        isEmpty,
      );
      await stores[0].write(item, null);
      await expectLater(stores[0].original(item), throwsFormatException);
    } finally {
      for (final store in stores) {
        final path = '${await getDatabasesPath()}/${store.name}.db';
        await (await openDatabase(path)).close();
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: store.name);
      }
    }
  });
  testWidgets(
    'Chinese PDF, upgrade, encrypted original, duplicate, restore, erase',
    (tester) async {
      final name = 'test.files.${DateTime.now().microsecondsSinceEpoch}';
      final store = DeviceMemoryStore(name: name);
      final path = '${await getDatabasesPath()}/$name.db';
      try {
        final old = await openDatabase(
          path,
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE records (id TEXT PRIMARY KEY, rev TEXT NOT NULL, payload BLOB NOT NULL)',
          ),
        );
        await old.close();
        final pdf = await exportDocument(
          Memory(
            title: '出行计划',
            body: '东京银座酒店\n退款条款',
            subject: Subject.travel,
            date: DateTime(2026, 12, 18),
          ),
          'pdf',
        );
        final m = await importFile('行程单.pdf', pdf);
        expect(m.body, contains('东京银座酒店'));
        expect(m.body, contains('退款条款'));
        expect(m.allowed, isFalse);
        await store.attach(m, pdf);
        final db = await openDatabase(path);
        final row = (await db.query('originals')).single;
        expect(row['payload'], isNot(orderedEquals(pdf)));
        expect((row['payload'] as List<int>).length, pdf.length + 28);
        await expectLater(
          store.attach(await importFile('copy.pdf', pdf), pdf),
          throwsFormatException,
        );
        final archived = m.change(title: '新名称', archived: true);
        await store.write(m, archived);
        await expectLater(store.original(m), throwsFormatException);
        await db.close();
        final reopened = (await store.read()).single;
        expect(reopened.archived, isTrue);
        final restored = reopened.change(archived: false);
        await store.write(reopened, restored);
        expect(await store.original(restored), orderedEquals(pdf));
        await store.write(restored, null);
        final db2 = await openDatabase(path);
        expect(await db2.query('originals'), isEmpty);
        await db2.close();
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
  testWidgets(
    'encrypted memory rejects stale writes and corrupted ciphertext',
    (tester) async {
      final name = 'test.memory.${DateTime.now().microsecondsSinceEpoch}';
      final store = DeviceMemoryStore(name: name);
      final path = '${await getDatabasesPath()}/$name.db';
      final first = Memory(
        subject: Subject.project,
        title: 'Private sample title',
        body: 'Private sample text',
        date: DateTime(2026, 12, 18),
      );
      final next = first.change(allowed: false);
      try {
        await store.write(null, first);
        final db = await openDatabase(path);
        final row = (await db.query('records')).single;
        final payload = row['payload'] as List<int>;
        expect(
          utf8.decode(payload, allowMalformed: true),
          isNot(contains('Private sample')),
        );
        await db.close();
        expect(
          (await DeviceMemoryStore(name: name).read()).single.body,
          first.body,
        );
        await store.write(first, next);
        await expectLater(store.write(first, null), throwsFormatException);
        expect((await store.read()).single.allowed, isFalse);
        await store.write(next, null);
        expect(await store.read(), isEmpty);
        await store.write(null, first);
        final current = await openDatabase(path);
        await current.update('records', {'rev': 'invalid'});
        await expectLater(store.read(), throwsA(anything));
        await current.close();
      } finally {
        await deleteDatabase(path);
        await const FlutterSecureStorage(
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.unlocked_this_device,
          ),
        ).delete(key: name);
      }
    },
  );
}
