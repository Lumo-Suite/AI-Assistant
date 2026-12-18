import 'dart:convert';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/vault.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_trips.dart';
import 'package:ai_assistant/mail_trip_page.dart';
import 'package:enough_mail/mime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

const sender = 'reservations@example.invalid';
const account = 'test@example.invalid';
final now = DateTime.utc(2027, 1, 1);
MimeMessage receipt(
  String id, {
  String from = sender,
  String status = 'ReservationConfirmed',
  bool hotel = false,
  bool rail = false,
  String? start,
}) {
  final data = jsonEncode({
    '@type': rail
        ? 'TrainReservation'
        : hotel
        ? 'LodgingReservation'
        : 'FlightReservation',
    'reservationStatus': status,
    'reservationId': id,
    'underName': 'Private Name',
    'reservationFor': rail
        ? {
            '@type': 'TrainTrip',
            'trainNumber': 'ICE 123',
            'departureStation': 'Berlin',
            'arrivalStation': 'Paris',
            'departureTime': start ?? '2032-01-03T08:30:00+01:00',
            'arrivalTime': '2032-01-03T16:00:00+01:00',
          }
        : hotel
        ? {'name': 'Test Hotel', 'address': 'Tokyo'}
        : {
            '@type': 'Flight',
            'flightNumber': 'CX73',
            'departureAirport': 'HKG',
            'arrivalAirport': 'HND',
            'departureTime': start ?? '2032-01-03T08:30:00+08:00',
            'arrivalTime': '2032-01-03T14:00:00+09:00',
          },
    if (hotel) ...{
      'checkinTime': '2032-01-03T15:00:00+09:00',
      'checkoutTime': '2032-01-07T10:00:00+09:00',
    },
  });
  return MimeMessage.parseFromText(
    'From: Airline <$from>\r\nSubject: Hotel and flight\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<script type="application/ld+json">$data</script>',
  );
}

MailTrips reopen(MailTrips trips) =>
    MailTrips.decode(jsonDecode(jsonEncode(trips)));

void main() {
  late TestStore db;
  late MailTrips queue;
  setUp(() {
    db = TestStore();
    queue = MailTrips()..enabled = true;
  });
  test('a cancellation or change in visible mail blocks automatic import of stale confirmed markup', () async {
    queue.allow(sender, true);
    for (final (i, subject) in [
      'Flight cancelled',
      'Schedule update',
    ].indexed) {
      final m = MimeMessage.parseFromText(
        'From: Airline <$sender>\r\nSubject: $subject\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n'
        '<p>${i == 0 ? "Status message" : "Flight rescheduled"}</p>'
        '<section itemscope itemtype="https://schema.org/FlightReservation">'
        '<meta itemprop="reservationNumber" content="AB$i">'
        '<link itemprop="reservationStatus" href="https://schema.org/Confirmed">'
        '<div itemscope itemprop="reservationFor">'
        '<meta itemprop="flightNumber" content="AB123">'
        '<meta itemprop="departureAirport" content="HKG">'
        '<meta itemprop="arrivalAirport" content="HND">'
        '<meta itemprop="departureTime" content="2032-01-03T08:30:00+08:00">'
        '<meta itemprop="arrivalTime" content="2032-01-03T14:00:00+09:00">'
        '</div></section>',
      );
      queue.collect(m, account, '3:$i', now);
    }
    queue = reopen(queue);
    expect(queue.rows, hasLength(2));
    for (final item in queue.rows.values) {
      expect(item.draft.warning, contains('邮件中有取消或变更提示'));
      expect(item.decision, TripDecision.review);
    }
    expect(await queue.apply(db, () async {}, now), 0);
    expect(db.rows, isEmpty);
  });
  test('mixed-status legs from one order always require review in either order', () async {
    queue.allow(sender, true);
    for (final (i, state) in [
      'ReservationCancelled',
      'ReservationModified',
      'ReservationPending',
    ].indexed) {
      for (final reverse in [true, false]) {
        final locator = 'XY$i$reverse';
        final confirmed = receipt(locator).decodeTextHtmlPart()!;
        final other = receipt(
          locator,
          status: state,
        ).decodeTextHtmlPart()!.replaceAll('HKG', 'KIX');
        final body = reverse ? '$other$confirmed' : '$confirmed$other';
        final m = MimeMessage.parseFromText(
          'From: Airline <$sender>\r\nSubject: Booking\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n$body',
        );
        queue.collect(m, account, '5:${queue.rows.length}', now);
      }
    }
    expect(queue.rows, hasLength(12));
    expect(
      reopen(queue).rows.values.map((r) => r.decision),
      everyElement(TripDecision.review),
    );
    expect(await queue.apply(db, () async {}, now), 0);
    expect(db.rows, isEmpty);
  });
  test('a cancellation beyond the queue limit blocks all remaining segments', () async {
    queue.allow(sender, true);
    for (var i = 0; i < 198; i++) {
      queue.collect(receipt('P$i'), account, '1:$i', now);
    }
    final first = receipt('AB').decodeTextHtmlPart()!;
    final second = first.replaceAll('HKG', 'HND').replaceAll('CX73', 'CX74');
    final last = first.replaceAll(
      'ReservationConfirmed',
      'ReservationCancelled',
    );
    final mail = MimeMessage.parseFromText(
      'From: Airline <$sender>\r\nSubject: Booking\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n$first$second$last',
    );
    queue.collect(mail, account, '1:201', now);
    expect(queue.full, isTrue);
    final rows = queue.rows.values.where((r) => r.locator == 'AB');
    expect(rows, hasLength(2));
    expect(rows.map((r) => r.decision), everyElement(TripDecision.review));
    expect(queue.scanned, isNot(contains('1:201')));
    expect(queue.needs('1:201'), isFalse);
    queue.rows.values.first.decision = TripDecision.ignored;
    queue.clearHistory();
    queue = reopen(queue);
    expect(queue.needs('1:201'), isTrue);
    queue.collect(mail, account, '1:201', now);
    final recovered = queue.rows.values.where((r) => r.locator == 'AB');
    expect(recovered, hasLength(3));
    expect(
      recovered.where((r) => r.draft.state == LegState.cancelled),
      hasLength(1),
    );
    expect(recovered.map((r) => r.decision), everyElement(TripDecision.review));
    expect(queue.scanned, contains('1:201'));
  });
  test('rail extraction and automatic addition require independent consent, support undo and rescan', () async {
    queue.allow(sender, true);
    queue.collect(receipt('R', rail: true), account, '1:1', now);
    queue = reopen(queue);
    expect(queue.rows, isEmpty);
    expect(queue.railEnabled, isFalse);
    queue.setRail(true);
    expect(queue.needs('1:1'), isTrue);
    queue.collect(receipt('R', rail: true), account, '1:1', now);
    expect(queue.rows.values.single.decision, TripDecision.review);
    queue.allow(sender, true, rail: true);
    queue = reopen(queue);
    expect(queue.needs('1:1'), isFalse);
    queue.collect(receipt('Q', rail: true), account, '1:2', now);
    expect(await queue.apply(db, () async {}, now), 1);
    final order = Reservation.decode(db.rows.single);
    expect(order.current.kind, LegKind.rail);
    expect(order.current['出发地'], 'Berlin');
    expect(order.record.source, contains('1:2'));
    expect(travelEvents([order]), hasLength(2));
    await queue.undo(queue.rows.values.last, db);
    queue = reopen(queue);
    queue.collect(receipt('Q', rail: true), account, '1:3', now);
    expect(await queue.apply(db, () async {}, now), 0);
    expect(db.rows, isEmpty);
    queue.collect(receipt('X', rail: true), account, '1:4', now);
    queue.collect(
      receipt('X', rail: true, status: 'ReservationCancelled'),
      account,
      '1:5',
      now,
    );
    expect(await queue.apply(db, () async {}, now), 0);
    queue.collect(receipt('Z', rail: true), account, '1:6', now);
    queue.setRail(false);
    queue = reopen(queue);
    expect(queue.railSenders, isEmpty);
    expect(queue.senders, contains(sender));
    expect(await queue.apply(db, () async {}, now), 0);
  });
  test('multi-city rail, flight and hotel are ordered by UTC, then rail changes and cancellation stay scoped', () async {
    queue.setRail(true);
    queue.allow(sender, true);
    queue.allow(sender, true, rail: true);
    queue.collect(receipt('R', rail: true), account, '1:3', now);
    queue.collect(receipt('H', hotel: true), account, '1:2', now);
    queue.collect(receipt('F'), account, '1:1', now);
    expect(await queue.apply(db, () async {}, now), 3);
    final orders = db.rows.map(Reservation.decode).toList();
    final events = travelEvents(orders);
    expect(events.map((e) => e.order.current['订单号']), [
      'F',
      'F',
      'H',
      'R',
      'R',
      'H',
    ]);
    expect(events[3].utc, DateTime.utc(2032, 1, 3, 7, 30));
    final original = orders.firstWhere((r) => r.current.kind == LegKind.rail);
    var current = original;
    for (final status in ['ReservationModified', 'ReservationCancelled']) {
      final key = status == 'ReservationModified' ? '1:4' : '1:5';
      queue.collect(
        receipt(
          'R',
          rail: true,
          status: status,
          start: '2032-01-03T09:30:00+01:00',
        ),
        account,
        key,
        now,
      );
      expect(await queue.apply(db, () async {}, now), 0);
      final item = queue.rows.values.last;
      expect(item.decision, TripDecision.review);
      final revised = Leg(LegKind.rail, item.draft.state, {
        ...item.draft.fields,
        '日程': '显示',
      });
      current = Reservation.decode(Reservation.revise(revised, prior: current));
      expect(current.record.source, contains(key));
      final next = travelEvents([
        current,
        ...orders.where((r) => r.current.kind != LegKind.rail),
      ]);
      if (status == 'ReservationModified') {
        expect(next[3].utc, DateTime.utc(2032, 1, 3, 8, 30));
      } else {
        expect(next.map((v) => v.order.current['订单号']), ['F', 'F', 'H', 'H']);
        expect(current.history, hasLength(3));
        expect(itineraryCalendar([current]), contains('STATUS:CANCELLED'));
      }
    }
  });
  test(
    'a train during a flight needs review even in another timezone',
    () async {
      queue.setRail(true);
      queue.allow(sender, true);
      queue.allow(sender, true, rail: true);
      queue.collect(receipt('F'), account, '1:1', now);
      queue.collect(
        receipt('R', rail: true, start: '2032-01-03T05:30:00+01:00'),
        account,
        '1:2',
        now,
      );
      expect(await queue.apply(db, () async {}, now), 1);
      expect(queue.rows.values.last.decision, TripDecision.review);
      expect(Reservation.decode(db.rows.single).current.kind, LegKind.flight);
    },
  );
  test('rail rescan never repeats a cleared prior flight', () async {
    queue.allow(sender, true);
    queue.collect(receipt('F'), account, '1:1', now);
    expect(await queue.apply(db, () async {}, now), 1);
    await queue.undo(queue.rows.values.single, db);
    queue.clearHistory();
    queue.setRail(true);
    queue.collect(receipt('F'), account, '1:1', now);
    expect(queue.rows, isEmpty);
    expect(queue.needs('1:1'), isFalse);
  });
  test(
    'old mail settings are opt-in and disabled inbox never persists candidates',
    () {
      final p = MailProgress(('test.invalid', account, 'demo'));
      p.inbox.setEnabled(true);
      expect(
        MailProgress.decode(jsonDecode(jsonEncode(p))).trips.enabled,
        isFalse,
      );
      p.trips = queue;
      queue.collect(receipt('X'), account, '1:1', now);
      expect(queue.count, 1);
      expect(jsonEncode(p), isNot(contains('Private Name')));
      p.inbox.setEnabled(false);
      expect(
        MailProgress.decode(jsonDecode(jsonEncode(p))).trips.rows,
        isEmpty,
      );
    },
  );
  for (final hotel in [false, true]) {
    test(
      'authorized import, replay, calendar, undo and replay after reopening hotel=$hotel',
      () async {
        queue.collect(receipt('A', hotel: hotel), account, '1:1', now);
        queue.allow(sender, true);
        queue.collect(receipt('B', hotel: hotel), account, '1:2', now);
        queue.collect(
          receipt('C', hotel: hotel, from: 'other@example.invalid'),
          account,
          '1:3',
          now,
        );
        queue = reopen(queue);
        expect(await queue.apply(db, () async {}, now), 1);
        expect(queue.count, 2);
        final order = Reservation.decode(db.rows.single);
        expect(order.current['订单号'], 'B');
        expect(order.record.source, contains('1:2'));
        expect(travelEvents([order]), hasLength(2));
        expect(itineraryCalendar([order]), contains('STATUS:CONFIRMED'));
        queue.collect(receipt('B', hotel: hotel), account, '1:4', now);
        expect(await queue.apply(db, () async {}, now), 0);
        expect(queue.rows, hasLength(3));
        await queue.undo(
          queue.rows.values.firstWhere((r) => r.decision == TripDecision.added),
          db,
        );
        queue = reopen(queue);
        queue.collect(receipt('B', hotel: hotel), account, '2:1', now);
        expect(await queue.apply(db, () async {}, now), 0);
        expect(db.rows, isEmpty);
      },
    );
  }
  test('revocation and cancellation conflict suppress pending jobs', () async {
    queue.allow(sender, true);
    queue.collect(receipt('A'), account, '1:1', now);
    queue.collect(
      receipt('A', status: 'ReservationCancelled'),
      account,
      '1:2',
      now,
    );
    queue.collect(
      receipt('B', status: 'ReservationModified'),
      account,
      '1:3',
      now,
    );
    queue.collect(
      receipt('C', start: '2025-01-01T10:00Z'),
      account,
      '1:4',
      now,
    );
    expect(await queue.apply(db, () async {}, now), 0);
    queue.collect(receipt('D'), account, '1:5', now);
    queue.allow(sender, false);
    expect(await queue.apply(db, () async {}, now), 0);
    expect(queue.count, 5);
    expect(db.rows, isEmpty);
  });
  test('interruption after insert recovers exact revision and protects later edits', () async {
    queue.allow(sender, true);
    queue.collect(receipt('A'), account, '1:1', now);
    late MailTrips disk;
    await expectLater(
      queue.apply(db, () async {
        if (db.rows.isNotEmpty) throw StateError('interrupted');
        disk = reopen(queue);
      }, now),
      throwsStateError,
    );
    expect(disk.rows.values.single.decision, TripDecision.writing);
    expect(await disk.apply(db, () async {}, now), 0);
    final item = disk.rows.values.single;
    expect(item.decision, TripDecision.added);
    final row = db.rows.single;
    await db.write(row, row.change(title: 'Edited'));
    await expectLater(disk.undo(item, db), throwsFormatException);
    expect(db.rows.single.title, 'Edited');
  });
  test('overlapping hotel stays require review and clearing history preserves pending items', () async {
    queue.allow(sender, true);
    queue.collect(receipt('First', hotel: true), account, '1:1', now);
    expect(await queue.apply(db, () async {}, now), 1);
    queue.collect(receipt('Second', hotel: true), account, '1:2', now);
    expect(await queue.apply(db, () async {}, now), 0);
    expect(queue.count, 1);
    queue.full = true;
    queue.clearHistory();
    expect(queue.rows.values.single.locator, 'SECOND');
    expect(queue.full, isFalse);
    expect(db.rows, hasLength(1));
  });
  testWidgets(
    'brief excludes paused mail and clears the travel count when locked',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = SharedPreferencesAsync();
      final p = MailProgress(('test.invalid', account, 'demo'));
      final other = MailProgress((
        'test.invalid',
        'other@example.invalid',
        'demo',
      ))..paused = true;
      for (final a in [p, other]) {
        a.inbox.setEnabled(true);
        a.trips.enabled = true;
        a.trips.collect(receipt('A'), a.login.$2, '1:1', now);
      }
      await t.pumpWidget(
        MaterialApp(
          home: Brief(
            agenda: Agenda(prefs),
            accounts: () async => [
              (id: 1, progress: p),
              (id: 2, progress: other),
            ],
            edit: (_) async {},
            save: (_) async => true,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('邮件行程 · 待核对 1 项'), findsOneWidget);
      await prefs.setString('personal.ledger.v1', Vault.prefix);
      await t.tap(find.byTooltip('刷新'));
      await t.pumpAndSettle();
      expect(find.textContaining('邮件行程'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );
  test('stale mailbox checkpoint prevents insertion', () async {
    queue.allow(sender, true);
    queue.collect(receipt('A'), account, '1:1', now);
    await expectLater(
      queue.apply(db, () async => throw StateError('revoked'), now),
      throwsStateError,
    );
    expect(db.rows, isEmpty);
    await queue.apply(db, () async {}, now);
    expect(queue.rows.values.single.decision, TripDecision.review);
  });
  testWidgets(
    'small phone authorizes sender and ignores/restores a single item',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final p = MailProgress(('test.invalid', account, 'demo'));
      p.inbox.setEnabled(true);
      p.trips = queue;
      queue.collect(receipt('A'), account, '1:1', now);
      await t.pumpWidget(
        MaterialApp(
          home: MailTripPage(
            account: 3,
            store: db,
            accounts: () async => [(id: 3, progress: p)],
            change: (id, edit) async {
              expect(id, 3);
              await edit(queue);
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

      await tap(find.byTooltip('邮件行程操作'));
      await tap(find.text('自动加入此地址的新订单'));
      await tap(find.text('开启自动加入'));
      expect(queue.senders, contains(sender));
      await tap(find.byTooltip('邮件行程操作'));
      await tap(find.text('忽略'));
      expect(queue.count, 0);
      await tap(find.text('处理历史 · 1'));
      await tap(find.byTooltip('邮件行程操作'));
      await tap(find.text('恢复核对'));
      expect(queue.count, 1);
      expect(t.takeException(), isNull);
    },
  );
}
