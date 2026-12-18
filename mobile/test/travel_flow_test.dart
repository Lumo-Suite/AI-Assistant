import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/inbox_page.dart';
import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/itinerary_page.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/main.dart';
import 'package:enough_mail/mime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'knowledge_test.dart' show TestStore;

const hotel = '''Hotel: Ginza
Booking ID: Room1
Address: Tokyo
Check-in: 2027-01-02 15:00
Check-out: 2027-01-06 11:00
Time zone: Asia/Tokyo
Free cancellation until: 2027-01-01 18:00''';

void main() {
  test('departure alarm crosses midnight, follows changes and disappears on cancellation', () {
    Reservation save(String time, LegState state, [Reservation? old]) {
      final leg = Leg(LegKind.flight, state, {
        '名称': 'MU1',
        '出发地': 'PVG',
        '目的地': 'HND',
        '订单号': 'x',
        '来源': 'test',
        '开始': '2027-01-03 $time',
        '开始时区': 'Asia/Shanghai',
        '结束': '2027-01-03 08:00',
        '结束时区': 'Asia/Tokyo',
        '日程': '显示',
        '提前出门': '180',
      });
      return Reservation.decode(Reservation.revise(leg, prior: old));
    }

    final first = save('01:30', LegState.booked);
    final event = travelEvents([first]).first;
    expect(event.localTime, '2027-01-02 22:30');
    expect(event.action, '出门');
    expect(itineraryCalendar([first]), contains('TRIGGER:-PT180M'));
    final changed = save('04:00', LegState.changed, first);
    expect(travelEvents([changed]).first.localTime, '2027-01-03 01:00');
    final cancelled = save('04:00', LegState.cancelled, changed);
    expect(travelEvents([cancelled]), isEmpty);
    expect(itineraryCalendar([cancelled]), isNot(contains('VALARM')));
  });
  test(
    'multi-city message isolates each segment and inherits the common locator',
    () {
      final drafts = OrderDraft.parseAll('''PNR: AB123
Segment 1
Flight: MU1
From: PVG
To: HND
Departure: 2027-01-01 23:00
Departure time zone: Asia/Shanghai
Arrival: 2027-01-02 03:00
Arrival time zone: Asia/Tokyo
Gate: 24
Segment 2
Flight: MU2
From: HND
To: PVG
Departure: 2027-01-04 10:00
Departure time zone: Asia/Tokyo
Arrival: 2027-01-04 12:00
Arrival time zone: Asia/Shanghai''', 'test');
      expect(drafts, hasLength(2));
      final legs = [for (final d in drafts) Leg(d.kind, d.state, d.fields)];
      expect(legs.map((l) => l['订单号']), ['AB123', 'AB123']);
      expect(legs.last['登机口'], '');
      expect(legs.first.end.difference(legs.first.start).inHours, 3);
      final events = travelEvents([
        for (final l in legs)
          Reservation.decode(
            Reservation.revise(Leg(l.kind, l.state, {...l.fields, '日程': '显示'})),
          ),
      ]);
      expect(events, hasLength(4));
      expect(events.first.details, contains('登机口 · 24'));
      expect(events.last.date, day(legs.last.end.toLocal()));
    },
  );
  test(
    'html table keeps lines and ignores injected title or gate in scripts',
    () {
      final raw = MimeMessage.parseFromText(
        'Subject: flight\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<script>Gate: bad</script><table><tr><td>Flight:</td><td>AB12</td></tr><tr><td>PNR:</td><td>XYZ</td></tr></table><br>Gate: 2',
      );
      final draft = OrderDraft.parse(messageText(raw), 'html');
      expect(draft.fields['订单号'], 'XYZ');
      expect(draft.fields['名称'], 'AB12');
      expect(draft.fields['登机口'], '2');
    },
  );
  testWidgets(
    'phone inbox retries original, reviews then explicitly publishes hotel dates',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore();
      final account = MailProgress((
        'test.invalid',
        'user@example.invalid',
        'test',
      ));
      final message = InboxMessage(
        '2:3',
        'demo',
        'Hotel reservation',
        'Ginza',
        null,
      );
      account.inbox.setEnabled(true);
      account.inbox.refresh([message]);
      int calls = 0;
      await t.pumpWidget(
        MaterialApp(
          home: InboxPage(
            accounts: [(id: 2, progress: account)],
            trips: store,
            readOriginal: (id, key) async {
              expect(id, 2);
              expect(key, message.key);
              if (calls++ == 0) throw StateError('offline');
              return hotel;
            },
          ),
        ),
      );
      Future<void> tap(String label) async {
        final f = find.text(label);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(message.subject);
      await tap('从原文提取行程');
      expect(find.textContaining('原文读取失败'), findsOneWidget);
      await tap('从原文提取行程');
      expect(store.rows, isEmpty);
      await tap('显示在日程和消息中心');
      await tap('保存本机行程');
      final row = Reservation.decode(store.rows.single);
      expect(row.record.source, contains(message.key));
      expect(travelEvents([row]).map((e) => e.action), ['免费取消截止', '入住', '退房']);
      final revised = Leg(
        row.current.kind,
        row.current.state,
        {...row.current.fields}..remove('日程'),
      );
      expect(
        travelEvents([
          Reservation.decode(Reservation.revise(revised, prior: row)),
        ]),
        isEmpty,
      );
    },
  );
  testWidgets(
    'live brief follows reschedule, cancellation and deletion without duplicating tasks',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final agenda = Agenda(SharedPreferencesAsync());
      final store = TestStore();
      final draft = OrderDraft.parse(hotel, 'mail');
      final now = DateTime.now().toUtc();
      final leg = Leg(draft.kind, draft.state, {
        ...draft.fields,
        '日程': '显示',
        '开始时区': 'UTC',
        '结束时区': 'UTC',
        '开始': localStamp(now.add(const Duration(hours: 12))),
        '结束': localStamp(now.add(const Duration(days: 2))),
        '免费取消': localStamp(now.add(const Duration(hours: 3))),
      });
      final initial = Reservation.revise(leg);
      await store.write(null, initial);
      await t.pumpWidget(
        MaterialApp(
          home: Home(agenda: agenda, trips: store),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('消息中心'));
      await t.pumpAndSettle();
      expect(find.text('入住 · Ginza'), findsOneWidget);
      expect(find.text('免费取消截止 · Ginza'), findsOneWidget);
      final updated = Reservation.revise(
        Leg(leg.kind, LegState.changed, {
          ...leg.fields,
          '名称': 'New',
          '免费取消': '',
        }),
        prior: Reservation.decode(initial),
      );
      await store.write(initial, updated);
      itineraryChanges.value++;
      await t.pumpAndSettle();
      expect(find.text('入住 · New'), findsOneWidget);
      expect(find.text('入住 · Ginza'), findsNothing);
      expect(find.text('免费取消截止 · Ginza'), findsNothing);
      final cancelled = Reservation.revise(
        Leg(leg.kind, LegState.cancelled, leg.fields),
        prior: Reservation.decode(updated),
      );
      await store.write(updated, cancelled);
      itineraryChanges.value++;
      await t.pumpAndSettle();
      expect(find.text('近期行程'), findsNothing);
      expect(find.text('暂无到期事项'), findsOneWidget);
      await store.write(cancelled, null);
      itineraryChanges.value++;
      await t.pumpAndSettle();
      expect(agenda.entries, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
}
