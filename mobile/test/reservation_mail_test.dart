import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/itinerary_page.dart';
import 'package:ai_assistant/reservation_mail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

String script(Object value) =>
    '<script type="application/ld+json">${jsonEncode(value)}</script>';

Uint8List mail(String markup) => utf8.encode(
  'Subject: Travel confirmation\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n$markup',
);

const flight = {
  '@type': 'Flight',
  'flightNumber': '73',
  'airline': {'iataCode': 'CX'},
  'departureTime': '2027-01-03T01:00:00+0800',
  'arrivalTime': '2027-01-03T06:00:00+09:00',
  'departureAirport': {'iataCode': 'HKG'},
  'arrivalAirport': {'iataCode': 'HND'},
  'departureTerminal': 'T2',
  'departureGate': '207',
};
const booking = {
  '@type': 'FlightReservation',
  'reservationNumber': 'X123',
  'reservationStatus': 'https://schema.org/ReservationConfirmed',
  'reservationFor': flight,
  'underName': {'name': 'sensitive-passenger'},
  'ticketToken': 'sensitive-code',
  'checkinUrl': 'https://example.invalid/sensitive',
};

void main() {
  test(
    'truncated mail cannot silently authorize an earlier confirmed segment',
    () {
      final full = [
        for (var i = 0; i < 50; i++) {...booking, 'reservationNumber': 'T$i'},
      ];
      expect(
        structuredOrders(
          script([...full, full.first]),
          'mail',
        ).where((d) => d.warning != null),
        isEmpty,
      );
      final changes = structuredOrders(
        script([
          ...full,
          {...full.first, 'reservationStatus': 'Cancelled'},
        ]),
        'mail',
      );
      expect(changes, hasLength(50));
      expect(changes.map((d) => d.warning), everyElement(contains('超过 50 段')));
    },
  );
  const rail = '''
  <div itemscope itemtype="https://schema.org/TrainReservation">
    <meta itemprop="reservationNumber" content="R012">
    <link itemprop="reservationStatus" href="https://schema.org/Modified">
    <div itemscope itemprop="underName"><span itemprop="name">Private Passenger</span></div>
    <div itemprop="reservationFor" itemscope>
      <span itemprop="trainNumber">G123</span>
      <div itemprop="departureStation" itemscope><span itemprop="name">上海虹桥</span></div>
      <span itemprop="arrivalStation">杭州东</span>
      <time itemprop="departureTime" datetime="2030-10-10T08:30:00+08:00"></time>
      <time itemprop="arrivalTime" datetime="2030-10-10T09:30:00+08:00"></time>
    </div>
  </div>''';
  const hotel = '''
  <section itemscope itemtype="http://schema.org/LodgingReservation">
    <meta itemprop="reservationNumber" content="H123">
    <link itemprop="reservationStatus" href="http://schema.org/Cancelled">
    <div itemprop="reservationFor" itemscope>
      <span itemprop="name">杭州测试酒店</span>
      <div itemprop="address" itemscope>
        <span itemprop="streetAddress">西湖路</span>
        <span itemprop="addressLocality">杭州</span>
      </div>
    </div>
    <meta itemprop="checkinTime" content="2030-10-10T15:00:00+08:00">
    <meta itemprop="checkoutTime" content="2030-10-11T11:00:00+08:00">
    <meta itemprop="freeCancellationUntil" content="2030-10-09T05:30:00Z">
  </section>''';
  test(
    'rail and lodging microdata preserve changes, dates, source and privacy',
    () {
      final drafts = emlDrafts(mail('$rail$hotel$rail'));
      expect(drafts, hasLength(2));
      final train = drafts.first;
      expect(train.warning, isNull);
      expect(train.state, LegState.changed);
      expect(train.fields['名称'], 'G123');
      expect(train.fields['来源'], contains('Travel confirmation'));
      expect(train.fields['出发地'], '上海虹桥');
      expect(train.fields['目的地'], '杭州东');
      expect(jsonEncode(train.fields), isNot(contains('Private Passenger')));
      final stay = drafts.last;
      expect(stay.warning, isNull);
      expect(stay.state, LegState.cancelled);
      expect(stay.fields['出发地'], '西湖路, 杭州');
      expect(stay.fields['免费取消'], '2030-10-09 13:30');
      expect(stay.fields['结束'], '2030-10-11 11:00');
    },
  );
  test('conflicting data and invalid cancellation offset require review', () {
    final malformed = hotel.replaceFirst('05:30:00Z', '05:30:00+25:00');
    final conflict = rail.replaceFirst(
      'G123</span>',
      'G123</span><meta itemprop="trainNumber" content="G999">',
    );
    final drafts = emlDrafts(mail('$malformed$conflict'));
    expect(drafts.first.warning, contains('免费取消时间待核对'));
    expect(drafts.last.warning, contains('同一字段出现不同值'));
    expect(drafts.last.fields['名称'], 'G123');
  });
  test(
    'online check-in and conditional cancellation are not status changes',
    () {
      final draft = OrderDraft.parse(
        'Online check-in\nFlight number: UA100\nCheck-in: open\nDeparture: 2027-01-03T11:00\nIf cancelled after Friday, fees apply\n可改签，改签费 200 元',
        'mail',
      );
      expect(draft.kind, LegKind.flight);
      expect(draft.fields['开始'], '2027-01-03 11:00');
      expect(draft.state, LegState.booked);
      expect(
        OrderDraft.parse(
          'Hotel: Ginza\nBooking status: Cancelled\n退改规则：可改签',
          'mail',
        ).state,
        LegState.cancelled,
      );
      expect(
        OrderDraft.parse(
          'Flight: ABC\nYour flight is not cancelled',
          'mail',
        ).state,
        LegState.booked,
      );
    },
  );
  test('multi-leg graph ignores scripts and duplicates, preserves absolute departure alarms', () {
    final second = {
      ...flight,
      'flightNumber': 'CX100',
      'departureTime': '2027-01-04T00:00Z',
      'arrivalTime': '2027-01-04T04:00Z',
    };
    final html = script({
      '@graph': [
        booking,
        {
          ...booking,
          'reservationFor': [flight, second],
        },
      ],
    });
    final drafts = emlDrafts(mail('<script>Gate: bad</script>$html$html'));
    expect(drafts, hasLength(2));
    expect(drafts.first.warning, isNull);
    expect(drafts.first.fields['名称'], 'CX73');
    expect(drafts.last.fields['名称'], 'CX100');
    expect(drafts.last.fields['开始时区'], 'UTC');
    expect(drafts.first.fields['出发航站楼'], 'T2');
    expect(drafts.first.fields['登机口'], '207');
    final leg = Leg(LegKind.flight, LegState.booked, {
      ...drafts.first.fields,
      '日程': '显示',
      '提前出门': '120',
    });
    expect(leg.end.difference(leg.start), const Duration(hours: 4));
    final row = Reservation.decode(Reservation.revise(leg));
    expect(row.record.body, isNot(contains('sensitive')));
    expect(travelEvents([row]).first.localTime, '2027-01-02 23:00');
    expect(itineraryCalendar([row]), contains('DTSTART:20270102T170000Z'));
    expect(() => Reservation.revise(leg, others: [row]), throwsFormatException);
  });

  test('hotel cancellation deadline uses check-in offset and cancellation removes events', () {
    final hotel = {
      '@type': 'LodgingReservation',
      'reservationId': 'R1',
      'reservationFor': {
        'name': 'Guest House',
        'address': {'streetAddress': 'ABC', 'addressLocality': 'Tokyo'},
      },
      'checkinTime': '2027-04-04T16:00:00+09:00',
      'checkoutTime': '2027-04-06T11:00:00+09:00',
      'freeCancellationUntil': '2027-04-03T08:00:00Z',
    };
    Reservation read(String status, [Reservation? old]) {
      final d = emlDrafts(mail(script({...hotel, 'reservationStatus': status})))
          .single;
      expect(d.warning, isNull);
      final leg = Leg(d.kind, d.state, {...d.fields, '日程': '显示'});
      expect(leg['出发地'], 'ABC, Tokyo');
      expect(leg['免费取消'], '2027-04-03 17:00');
      return Reservation.decode(Reservation.revise(leg, prior: old));
    }

    final row = read('ReservationConfirmed');
    expect(travelEvents([row]), hasLength(3));
    final changed = read('ReservationModified', row);
    expect(changed.current.state, LegState.changed);
    final cancelled = read('ReservationCancelled', changed);
    expect(cancelled.record.id, row.record.id);
    expect(travelEvents([cancelled]), isEmpty);
    expect(itineraryCalendar([cancelled]), contains('SEQUENCE:2'));
    expect(itineraryCalendar([cancelled]), contains('STATUS:CANCELLED'));
  });

  test('malformed structured script falls back to readable body, unknown zones stay unresolved', () {
    final draft = emlDrafts(
      mail(
        '<script type="application/ld+json">{bad}</script>Flight: AB12<br>PNR: X1',
      ),
    ).single;
    expect(draft.fields['名称'], 'AB12');
    final uncertain = emlDrafts(
      mail(
        script({
          ...booking,
          'reservationFor': {...flight, 'departureTime': '2027-01-03T01:00:00'},
        }),
      ),
    ).single;
    expect(uncertain.warning, contains('开始时区'));
    expect(
      () => instant('2027-01-03 01:00', 'UTC+14:30'),
      throwsFormatException,
    );
    expect(() => emlDrafts(mail('Newsletter only')), throwsFormatException);
    expect(() => emlDrafts(Uint8List(8388609)), throwsFormatException);
  });

  testWidgets(
    'a phone saves both legs of a round trip and cancels only the return',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final other = {
        ...flight,
        'flightNumber': '74',
        'departureAirport': flight['arrivalAirport'],
        'arrivalAirport': flight['departureAirport'],
        'departureTime': '2027-01-08T10:00:00+09:00',
        'arrivalTime': '2027-01-08T14:00:00+08:00',
      };
      final drafts = emlDrafts(
        mail(
          script({
            ...booking,
            'reservationFor': [flight, other],
          }),
        ),
      );
      final db = TestStore();
      await t.pumpWidget(
        MaterialApp(
          home: ItineraryPage(
            store: db,
            flightStore: TestStore(),
            draft: drafts.first,
            additional: [drafts.last],
          ),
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

      await tap('CX73');
      await tap('保存本机行程');
      await tap('CX74');
      await tap('新增独立行程');
      await tap('保存本机行程');
      expect(db.rows, hasLength(2));
      final first = db.rows.first;
      final cancel = structuredOrders(
        script({
          ...booking,
          'reservationFor': other,
          'reservationStatus': 'ReservationCancelled',
        }),
        '返程通知',
      ).single;
      await t.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ItineraryPage(
            store: db,
            flightStore: TestStore(),
            draft: cancel,
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap('更新 · CX74');
      await tap('保存本机行程');
      expect(db.rows, hasLength(2));
      expect(db.rows.first, same(first));
      final inbound = Reservation.decode(db.rows.last);
      expect(inbound.history.map((l) => l.state), [
        LegState.booked,
        LegState.cancelled,
      ]);
      expect(inbound.history.first['来源'], contains('Travel confirmation'));
      expect(inbound.current['来源'], '返程通知');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'pending status blocks save until checked and removes saved leg from small-screen queue',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final drafts = emlDrafts(
        mail(
          script([
            {...booking, 'reservationStatus': 'ReservationPending'},
            {
              ...booking,
              'reservationId': 'Other',
              'reservationNumber': 'Other',
              'reservationFor': {...flight, 'flightNumber': '123'},
            },
          ]),
        ),
      );
      final db = TestStore();
      await t.pumpWidget(
        MaterialApp(
          home: ItineraryPage(
            store: db,
            draft: drafts.first,
            additional: drafts.skip(1).toList(),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String text) async {
        final item = find.text(text);
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      await tap('CX73');
      await tap('保存本机行程');
      expect(db.rows, isEmpty);
      await tap('已核对订单状态与时间');
      await tap('保存本机行程');
      expect(db.rows, hasLength(1));
      expect(find.text('邮件行程 · 待核对 1 段'), findsOneWidget);
      expect(find.text('CX123'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
