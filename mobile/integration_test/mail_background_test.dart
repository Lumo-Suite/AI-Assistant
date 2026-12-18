import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/mail_trips.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:enough_mail/mime.dart' show MimeMessage;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flutter/material.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

class _LockedStore implements MemoryStore {
  @override
  Future<List<Memory>> read() async => throw StateError('device locked');
  @override
  Future<void> write(Memory? before, Memory? after) async =>
      fail('locked store');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('background travel checkpoint, encrypted reopen, undo and revoke', (
    t,
  ) async {
    expect(await mailAccounts(), isEmpty);
    const name = 'assistant.test.autotravel.v1';
    const sender = 'airline@example.invalid';
    const account = 'test@example.invalid';
    final db = DeviceMemoryStore(name: name);
    expect(await db.read(), isEmpty);
    final id = await connectMail((
      'test.invalid',
      account,
      'demo',
    ), fetch: (p, save) async {});
    final html = jsonEncode({
      '@type': 'FlightReservation',
      'reservationId': 'TEST-AUTO-FLIGHT',
      'reservationStatus': 'ReservationConfirmed',
      'reservationFor': {
        'flightNumber': 'CX73',
        'departureAirport': 'HKG',
        'arrivalAirport': 'HND',
        'departureTime': '2036-12-12T10:00+08:00',
        'arrivalTime': '2036-12-12T15:00+09:00',
      },
    });
    final message = MimeMessage.parseFromText(
      'From: <$sender>\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<script type="application/ld+json">$html</script>',
    );
    Future<MailTrips> read() async =>
        (await mailAccounts()).single.progress!.trips;
    Future<bool> sync(String key) => syncMail(
      id: id,
      force: true,
      background: true,
      tripStore: db,
      fetch: (p, save) async {
        p.trips.collect(message, account, key, DateTime.now());
      },
    );
    try {
      await setInboxEnabled(id, true);
      expect((await read()).enabled, isFalse);
      await setTripRule(id, true);
      await changeTripRule(id, (q) async => q.allow(sender, true));
      expect(
        await syncMail(
          id: id,
          force: true,
          background: true,
          tripStore: _LockedStore(),
          fetch: (p, save) async =>
              p.trips.collect(message, account, '1:7', DateTime.now()),
        ),
        isFalse,
      );
      expect((await read()).retry, isTrue);
      expect((await mailAccounts()).single.progress!.failed, isFalse);
      expect(await db.read(), isEmpty);
      expect(
        await syncMail(
          id: id,
          tripStore: db,
          fetch: (p, save) async => fail('unexpected fetch'),
        ),
        isTrue,
      );
      expect((await read()).retry, isFalse);
      final item = (await read()).rows.values.single;
      expect(item.decision, TripDecision.added);
      final reopened = DeviceMemoryStore(name: name);
      final reservation = Reservation.decode((await reopened.read()).single);
      expect(reservation.record.id, item.recordId);
      expect(travelEvents([reservation]), hasLength(2));
      final sql = await openDatabase(
        '${await getDatabasesPath()}/mail_sync.db',
      );
      final row = (await sql.query('inbox')).single;
      expect(
        utf8.decode(row['data'] as List<int>, allowMalformed: true),
        isNot(contains('TEST-AUTO-FLIGHT')),
      );
      await changeTripRule(id, (q) async {
        await q.undo(q.rows[item.key]!, reopened);
      });
      expect(await sync('2:1'), isTrue);
      expect(await db.read(), isEmpty);
      expect((await read()).rows.values.single.decision, TripDecision.undone);
      final rail = jsonEncode({
        '@type': 'TrainReservation',
        'reservationId': 'TEST-AUTO-RAIL',
        'reservationStatus': 'ReservationConfirmed',
        'reservationFor': {
          'trainNumber': 'ICE123',
          'departureStation': 'Berlin',
          'arrivalStation': 'Paris',
          'departureTime': '2036-12-15T10:00+01:00',
          'arrivalTime': '2036-12-15T18:00+01:00',
        },
      });
      final train = MimeMessage.parseFromText(
        'From: <$sender>\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<script type="application/ld+json">$rail</script>',
      );
      await changeTripRule(id, (q) async {
        q.setRail(true);
        q.allow(sender, true, rail: true);
      });
      Future<bool> railSync() => syncMail(
        id: id,
        force: true,
        background: true,
        tripStore: db,
        fetch: (p, save) async {
          p.trips.collect(train, account, '2:2', DateTime.now());
        },
      );
      expect(await railSync(), isTrue);
      expect(await railSync(), isTrue);
      final ticket = Reservation.decode((await reopened.read()).single);
      expect(ticket.current.kind, LegKind.rail);
      expect(ticket.current['目的地'], 'Paris');
      expect((await read()).railSenders, contains(sender));
      expect(
        utf8.decode(
          (await sql.query('inbox')).single['data'] as List<int>,
          allowMalformed: true,
        ),
        isNot(contains('TEST-AUTO-RAIL')),
      );
      await changeTripRule(id, (q) async {
        await q.undo(
          q.rows.values.singleWhere((r) => r.draft.kind == LegKind.rail),
          reopened,
        );
        q.setRail(false);
      });
      expect((await read()).railSenders, isEmpty);
      expect(await reopened.read(), isEmpty);
      await setMailPaused(id, true);
      await expectLater(
        changeTripRule(id, (q) async => q.allow(sender, true)),
        throwsFormatException,
      );
      await setInboxEnabled(id, false);
      final cleared = await read();
      expect(cleared.enabled, isFalse);
      expect(cleared.rows, isEmpty);
      expect(cleared.senders, isEmpty);
    } finally {
      await disconnectMail(id);
      for (final row in await db.read()) {
        await db.write(row, null);
      }
      await deleteDatabase('${await getDatabasesPath()}/$name.db');
      await const FlutterSecureStorage().delete(key: name);
    }
  });
  testWidgets(
    'Beta 14 encrypted queue is readable before adding another inbox',
    (tester) async {
      expect(await mailAccounts(), isEmpty);
      const storage = FlutterSecureStorage(
        iOptions: IOSOptions(
          accessibility: KeychainAccessibility.first_unlock_this_device,
        ),
      );
      const name = 'assistant.mail.key.v1';
      expect(await storage.read(key: name), isNull);
      final db = await openDatabase('${await getDatabasesPath()}/mail_sync.db');
      final cipher = AesGcm.with256bits();
      final key = await cipher.newSecretKey();
      final box = await cipher.encrypt(
        utf8.encode(
          jsonEncode({
            'host': 'test.invalid',
            'user': 'old@example.invalid',
            'password': 'sample',
            'cursor': 45,
            'validity': 22,
            'success': 100,
            'more': false,
            'failed': false,
            'rows': [Bill(DateTime(2026, 12, 17), '交通', -200, '公交')],
            'cards': [],
            'warnings': [],
          }),
        ),
        secretKey: key,
      );
      await storage.write(
        key: name,
        value: base64Encode(await key.extractBytes()),
      );
      try {
        await db.insert('inbox', {
          'id': 1,
          'rev': 'previous',
          'data': Uint8List.fromList(box.concatenation()),
        });
        final old = (await mailAccounts()).single.progress!;
        expect(old.paused, isFalse);
        expect(old.inbox.enabled, isFalse);
        expect(old.cursor, 45);
        expect(old.rows.values.single.note, '公交');
        final next = await connectMail((
          'test.invalid',
          'new@example.invalid',
          'demo',
        ), fetch: (p, save) async {});
        try {
          await setMailPaused(1, true);
          final accounts = await mailAccounts();
          expect(accounts.singleWhere((a) => a.id == 1).progress!.count, 1);
          expect(
            accounts.singleWhere((a) => a.id == next).progress!.paused,
            isFalse,
          );
        } finally {
          await disconnectMail(next);
        }
      } finally {
        await disconnectMail(1);
      }
    },
  );
  testWidgets('register, encrypt, review and cancel a test inbox', (
    tester,
  ) async {
    expect(
      await mailAccounts(),
      isEmpty,
      reason: 'Requires empty test inboxes',
    );
    final id = await connectMail(
      ('test.invalid', 'test@example.invalid', 'sample'),
      fetch: (p, checkpoint) async {
        final row = Bill(DateTime(2026, 12, 15), '交通', -200, '测试');
        p.rows[row.id] = row;
      },
    );
    try {
      final status = (await mailAccounts()).single.progress!;
      expect(status.count, 1);
      await setInboxEnabled(id, true);
      final m = InboxMessage('1:5', 'demo', '测试', '请确认', null);
      await syncMail(
        id: id,
        force: true,
        fetch: (p, save) async {
          p.inbox.refresh([m]);
          await save();
        },
      );
      final update = m.review(
        draft: '仅测试本机草稿',
        replied: false,
        follow: true,
        star: true,
      );
      await saveInboxMessage(id, m, update);
      expect(
        (await mailAccounts())
            .single
            .progress!
            .inbox
            .messages
            .values
            .single
            .draft,
        update.draft,
      );
      await expectLater(saveInboxMessage(id, m, update), throwsA(anything));
      final later = update.setBriefUntil(DateTime(2030, 1, 1, 9));
      await saveInboxMessage(id, update, later);
      final restored =
          (await mailAccounts()).single.progress!.inbox.messages[m.key]!;
      expect(restored.briefUntil, later.briefUntil);
      expect(restored.draft, update.draft);
      await expectLater(
        saveInboxMessage(id, update, update),
        throwsA(anything),
      );
      expect(
        await originalMail(
          id,
          m.key,
          read: (p, key, save) async => 'source text',
        ),
        'source text',
      );
      await expectLater(
        originalMail(
          id,
          m.key,
          read: (p, key, save) async {
            await setMailPaused(id, true);
            return 'stale text';
          },
        ),
        throwsFormatException,
      );
      await expectLater(
        originalMail(
          id,
          m.key,
          read: (p, key, save) async => fail('paused account'),
        ),
        throwsFormatException,
      );
      await expectLater(
        saveInboxMessage(id, restored, update),
        throwsA(anything),
      );
      await setMailPaused(id, false);
      await setInboxEnabled(id, false);
      final cleared = (await mailAccounts()).single.progress!;
      expect(cleared.inbox.messages, isEmpty);
      expect(cleared.count, 1);
      expect(status.login.$1, 'test.invalid');
      await expectLater(
        renewMailAccess(
          'bad',
          id: id,
          fetch: (p, save) async {
            p.rows.clear();
            await save();
            throw const FormatException();
          },
        ),
        throwsFormatException,
      );
      expect((await mailAccounts()).single.progress!.login.$3, 'sample');
      await renewMailAccess(
        'replacement',
        id: id,
        fetch: (p, save) async {
          expect(p.count, 1);
          p.cursor = 123;
        },
      );
      final renewed = (await mailAccounts()).single.progress!;
      expect(renewed.login.$3, 'replacement');
      expect(renewed.cursor, 123);
      expect(renewed.rows.keys, status.rows.keys);
      await expectLater(
        connectMail((
          'test.invalid',
          'TEST@example.invalid',
          'duplicate',
        ), fetch: (_, _) async => fail('duplicate must not connect')),
        throwsA(isA<DuplicateMailbox>()),
      );
      final other = await connectMail(
        ('test.invalid', 'other@example.invalid', 'example'),
        fetch: (p, save) async {
          p.rows.addAll(renewed.rows);
        },
      );
      try {
        await tester.pumpWidget(const MaterialApp(home: MailSettings()));
        await tester.pumpAndSettle();
        expect(find.text('test@example.invalid'), findsOneWidget);
        expect(find.text('other@example.invalid'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await acknowledgeMail(id, status.plan);
        final accounts = await mailAccounts();
        expect(accounts.singleWhere((a) => a.id == id).progress!.count, 0);
        expect(accounts.singleWhere((a) => a.id == other).progress!.count, 1);
        final visits = <String>[];
        expect(
          await syncMail(
            force: true,
            fetch: (p, save) async {
              visits.add(p.login.$2);
              if (p.login.$2 == 'test@example.invalid') {
                throw const FormatException();
              }
              p.cursor = 200;
            },
          ),
          isFalse,
        );
        expect(visits, hasLength(2));
        expect(
          (await mailAccounts())
              .singleWhere((a) => a.id == other)
              .progress!
              .cursor,
          200,
        );
        await setMailPaused(id, true);
        visits.clear();
        await syncMail(
          force: true,
          fetch: (p, save) async {
            visits.add(p.login.$2);
          },
        );
        expect(visits, ['other@example.invalid']);
      } finally {
        await disconnectMail(other);
      }
      final remaining = (await mailAccounts()).single.progress!;
      expect(remaining.paused, isTrue);
      expect(remaining.login.$3, 'replacement');
      await setMailPaused(id, false);
      expect((await mailAccounts()).single.progress!.paused, isFalse);
    } finally {
      await disconnectMail(id);
    }
    expect(await mailAccounts(), isEmpty);
  });
}
