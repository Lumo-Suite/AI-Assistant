import 'dart:convert';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/itinerary_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final flight = OrderDraft.parse('''航班确认
订单号：ABC123
航班号：MU123
出发地：上海
目的地：东京
出发时间：2027-01-02 09:00
到达时间：2027-01-02 13:00
出发时区：Asia/Shanghai
到达时区：Asia/Tokyo
出发航站楼：T1
到达航站楼：T2
登机口：25''', '测试来源');
  final leg = Leg(flight.kind, flight.state, flight.fields);
  test('two time zones and impossible or ambiguous dates', () {
    expect(leg.start, DateTime.utc(2027, 1, 2, 1));
    expect(leg.end.difference(leg.start).inHours, 3);
    expect(leg['登机口'], '25');
    for (final d in [
      '2026-03-08 02:30',
      '2026-11-01 01:30',
      '2026-02-29 10:00',
    ]) {
      expect(() => instant(d, 'America/New_York'), throwsFormatException);
    }
    expect(() => instant('2026-01-01 08:00', 'Bad'), throwsFormatException);
  });
  test('multi-leg, change, cancellation, idempotent and safe export', () {
    final row = Reservation.decode(Reservation.revise(leg));
    expect(() => Reservation.revise(leg, others: [row]), throwsFormatException);
    final back = Leg(leg.kind, leg.state, {
      ...leg.fields,
      '开始': '2027-01-06 09:00',
      '结束': '2027-01-06 14:00',
      '出发地': '东京',
      '目的地': '上海',
      '开始时区': 'Asia/Tokyo',
      '结束时区': 'Asia/Shanghai',
    });
    final second = Reservation.decode(Reservation.revise(back, others: [row]));
    final changed = Reservation.decode(
      Reservation.revise(
        Leg(leg.kind, LegState.changed, {...leg.fields, '登机口': '17'}),
        prior: row,
      ),
    );
    expect(changed.current['登机口'], '17');
    final cancelled = Reservation.decode(
      Reservation.revise(
        Leg(leg.kind, LegState.cancelled, {
          ...changed.current.fields,
          '名称': '航班' * 40 + '\nBEGIN:VEVENT',
        }),
        prior: changed,
      ),
    );
    expect(cancelled.record.id, row.record.id);
    expect(cancelled.history.length, 3);
    final calendar = itineraryCalendar([cancelled, second]);
    expect(calendar, contains('DTSTART:20270102T010000Z'));
    expect(calendar, contains('SEQUENCE:2'));
    expect(calendar, contains('STATUS:CANCELLED'));
    expect(calendar, isNot(contains('ABC123')));
    expect(
      calendar.split('\r\n').where((s) => s == 'BEGIN:VEVENT'),
      hasLength(2),
    );
    expect(
      calendar.split('\r\n').every((s) => utf8.encode(s).length <= 75),
      isTrue,
    );
  });
  test('hotel deadline and train change and cancellation email', () {
    final hotel = OrderDraft.parse('''Hotel: Ginza
Booking ID: Room1
Address: Tokyo
Check-in: 2027-01-02 15:00
Check-out: 2027-01-06 11:00
Time zone: Asia/Tokyo
Free cancellation until: 2027-01-01 18:00''', 'test');
    final room = Leg(hotel.kind, hotel.state, hotel.fields);
    expect(room.kind, LegKind.hotel);
    expect(room.deadline, DateTime.utc(2027, 1, 1, 9));
    expect(
      itineraryCalendar([Reservation.decode(Reservation.revise(room))]),
      contains('TRIGGER;VALUE=DATE-TIME:20270101T080000Z'),
    );
    final train = OrderDraft.parse('高铁改签\n车次：G1\n订单号：xy', 'test');
    expect(train.kind, LegKind.rail);
    expect(train.state, LegState.changed);
    expect(OrderDraft.parse('机票已退票', 'test').state, LegState.cancelled);
  });
  testWidgets('review before writing and delete a trip on a small phone', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = TestStore();
    await t.pumpWidget(
      MaterialApp(
        home: ItineraryPage(store: store, draft: flight),
      ),
    );
    await t.pumpAndSettle();
    expect(store.rows, isEmpty);
    await t.tap(find.text('保存本机行程'));
    await t.pumpAndSettle();
    expect(store.rows, hasLength(1));
    await t.tap(find.text('MU123 · 已确认'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('删除本机行程'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认删除'));
    await t.pumpAndSettle();
    expect(store.rows, isEmpty);
  });
}
