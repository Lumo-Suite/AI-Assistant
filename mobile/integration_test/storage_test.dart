import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/ledger_background.dart';
import 'package:ai_assistant/ledger_lan.dart';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/family_share.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/meeting.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:ai_assistant/vault.dart';
import 'package:ai_assistant/versions_page.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:flutter/material.dart'
    show
        MaterialApp,
        Scaffold,
        TextButton,
        Text,
        Builder,
        Navigator,
        MaterialPageRoute,
        TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'released_formats.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late String name;
  late SharedPreferencesAsync prefs;
  PersonalStorage storage({bool fail = false}) => PersonalStorage(
    name: name,
    legacyPrefix: name,
    beforeCommit: fail
        ? () async => throw StateError('simulated disk full')
        : null,
  );
  setUp(() {
    name = 'test.personal.${DateTime.now().microsecondsSinceEpoch}';
    prefs = SharedPreferencesAsync();
  });
  tearDown(() async {
    await prefs.remove('$name$ledgerKey');
    await prefs.remove('$name${Agenda.key}');
    await prefs.remove('$name$meetingDraftKey');
    final path = '${await getDatabasesPath()}/$name.db';
    await (await openDatabase(path)).close();
    await deleteDatabase(path);
    await PersonalStorage.secure.delete(key: name);
    await PersonalStorage.secure.delete(key: '$name.device');
    await PersonalStorage.secure.delete(key: '$name.key.1');
    await PersonalStorage.secure.delete(key: '$name.key.2');
  });
  testWidgets(
    'meeting editor saves on exit and restores after database reopen',
    (t) async {
      final db = storage();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => Navigator.push<void>(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => MeetingPage(
                      agenda: Agenda(storage()),
                      save: (_) async => true,
                    ),
                  ),
                ),
                child: const Text('会议'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('会议'));
      await t.pumpAndSettle();
      const note = '待办：明天准备合同';
      await t.enterText(find.byType(TextField), note);
      await t.pump();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('会议'), findsOneWidget);
      await (await db.open()).close();
      expect(jsonDecode((await db.getString(meetingDraftKey))!)['text'], note);
      expect(await prefs.getString('$name$meetingDraftKey'), isNull);
      await t.tap(find.text('会议'));
      await t.pumpAndSettle();
      expect(find.text(note), findsOneWidget);
      await t.tap(find.byTooltip('清除草稿'));
      await t.pumpAndSettle();
      await t.tap(find.text('确认清除'));
      await t.pumpAndSettle();
      expect(await storage().versions(meetingDraftKey), isEmpty);
      expect(await storage().getString(meetingDraftKey), isNull);
    },
  );
  for (final sample in releasedFormats) {
    testWidgets('Beta ${sample.versions} rollback, migrate and reopen', (
      t,
    ) async {
      final old = {Agenda.key: sample.agenda, ledgerKey: sample.ledger};
      for (final pair in old.entries) {
        await prefs.setString('$name${pair.key}', pair.value);
        await expectLater(
          storage(fail: true).getString(pair.key),
          throwsStateError,
        );
        expect(await prefs.getString('$name${pair.key}'), pair.value);
        expect(await storage().versions(pair.key), isEmpty);
      }
      final api = storage();
      for (final pair in old.entries) {
        expect(await api.getString(pair.key), pair.value);
        expect(await prefs.getString('$name${pair.key}'), isNull);
        final versions = await api.versions(pair.key);
        expect(versions.map((v) => v.action), ['migration', 'backup']);
        final preview = await api.preview(pair.key, versions.last.id);
        expect(preview.current, preview.target);
        if (pair.key == ledgerKey) {
          expect(preview.target, (
            records: sample.count,
            balance: 484550,
            positions: 2,
          ));
        } else {
          expect(preview.target.records, 2);
        }
      }
      await (await api.open()).close();
      final reopened = storage();
      final agenda = Agenda(reopened);
      await agenda.read();
      expect(agenda.entries.map((e) => e.done), [false, true]);
      await agenda.replace(agenda.entries);
      expect(
        jsonDecode((await reopened.getString(Agenda.key))!),
        jsonDecode(sample.agenda),
      );
      final book = Book.decode((await reopened.getString(ledgerKey))!);
      expect(book.netWorth, 484550);
      expect(jsonDecode(jsonEncode(book)), jsonDecode(sample.ledger));
    });
  }
  testWidgets('health summary file opens after recipient key reload', (
    t,
  ) async {
    final directory = await Directory.systemTemp.createTemp('health-share');
    try {
      final file = File('${directory.path}/summary.health');
      final recipient = await storage().identity();
      final sender = await DeviceKey.create();
      final summary = HealthSummary('成员甲', ['费用 19.99']);
      await file.writeAsBytes(
        await summary.seal(sender, recipient.public),
        flush: true,
      );
      expect(await file.readAsString(), isNot(contains('成员甲')));
      await (await storage().open()).close();
      final opened = await HealthSummary.open(
        await storage().identity(),
        sender.public,
        await file.readAsBytes(),
      );
      expect(opened.member, '成员甲');
      expect(opened.lines, ['费用 19.99']);
    } finally {
      await directory.delete(recursive: true);
    }
  });
  testWidgets(
    'scheduled encrypted ledger, fixed port reuse, revoked and stale permission',
    (t) async {
      final db = storage();
      await db.getString(ledgerKey);
      final local = await db.identity();
      final remote = await DeviceKey.create();
      final channel = Channel(remote.public);
      await db.exchange(channel);
      await db.setString(
        ledgerKey,
        jsonEncode(
          Book([
            Bill(DateTime(2026, 12, 18), '购物', -350, '手机', id: 'phone'),
          ], {}),
        ),
      );
      var peer = Channel(local.public);
      var book = Book([
        Bill(DateTime(2026, 12, 18), '购物', -670, '电脑', id: 'host'),
      ], {});
      final address = (await lanAddresses()).first;
      var port = 0;
      for (var turn = 0; turn < 2; turn++) {
        final ready = Completer<LanTarget>();
        final session = LedgerExchange(
          remote,
          peer,
          book,
          autoMerge: true,
          verify: (p) async => expect(p.cursor, peer.cursor),
          persist: (p, b) async {
            peer = p;
            if (b != null) book = b;
          },
        );
        final result = session.start(
          listen: address,
          port: port,
          ready: ready.complete,
          wait: const Duration(seconds: 10),
        );
        final target = await ready.future.timeout(const Duration(seconds: 4));
        if (turn == 0) {
          port = target.port;
          await db.setLedgerSchedule(remote.public, '${address.address}:$port');
        }
        expect(target.port, port);
        final before = (await db.ledgerSchedule())!;
        expect(await syncScheduledLedger(storage: storage()), isTrue);
        expect(await result, ExchangeResult.synced);
        expect((await db.ledgerSchedule())!.status, contains('已同步'));
        expect(peer.cursor, 2);
        expect(book.items.map((b) => b.id), unorderedEquals(['phone', 'host']));
        final saved = Book.decode((await db.getString(ledgerKey))!);
        expect(
          saved.items.map((b) => b.id),
          unorderedEquals(['phone', 'host']),
        );
        await expectLater(
          db.verifyPeer((await db.peers()).single, scheduleId: before.id),
          throwsFormatException,
        );
      }
      final last = (await db.ledgerSchedule())!;
      final current = (await db.peers()).single;
      await expectLater(
        db.setLedgerSchedule(local.public, null),
        throwsFormatException,
      );
      await db.setLedgerSchedule(
        remote.public,
        last.endpoint,
        expected: last.id,
        status: '新状态',
      );
      await db.setLedgerSchedule(remote.public, null, expected: last.id);
      await expectLater(
        db.exchange(
          Channel(remote.public, cursor: current.cursor + 1),
          scheduleId: last.id,
        ),
        throwsFormatException,
      );
      expect(await syncScheduledLedger(storage: db), isTrue);
      expect(await db.ledgerSchedule(), isNull);
      await db.setLedgerSchedule(remote.public, last.endpoint);
      await db.exchange(current, revoke: true);
      expect(await db.ledgerSchedule(), isNull);
      await expectLater(
        db.setLedgerSchedule(remote.public, last.endpoint),
        throwsFormatException,
      );
    },
  );
  testWidgets('automatic exchange pauses on password ledger', (t) async {
    final db = storage();
    await db.getString(ledgerKey);
    final remote = (await DeviceKey.create()).public;
    await db.exchange(Channel(remote));
    const endpoint = '192.168.1.1:45678';
    await db.setLedgerSchedule(remote, endpoint);
    final vault = await Vault.create('scheduled-test-password');
    final encrypted = await vault.seal(Book([], {}));
    await db.setString(ledgerKey, encrypted);
    expect(await syncScheduledLedger(storage: storage()), isTrue);
    final plan = (await db.ledgerSchedule())!;
    expect(plan.status, contains('密码账本'));
    expect(await db.getString(ledgerKey), encrypted);
    await db.setLedgerSchedule(remote, null, expected: plan.id);
    await expectLater(
      db.setLedgerSchedule(remote, endpoint),
      throwsFormatException,
    );
  });
  testWidgets(
    'meeting migration, rollback, stale clear and encrypted erasure',
    (t) async {
      final oldKey = '$name$meetingDraftKey';
      const raw = '{"date":"2026-12-18","text":"草稿"}';
      final db = storage();
      await prefs.setString(oldKey, raw.replaceFirst('12-18', '02-30'));
      await expectLater(db.getString(meetingDraftKey), throwsFormatException);
      expect(await prefs.getString(oldKey), contains('02-30'));
      await prefs.setString(oldKey, raw);
      await expectLater(
        storage(fail: true).getString(meetingDraftKey),
        throwsStateError,
      );
      expect(await prefs.getString(oldKey), raw);
      expect(await db.versions(meetingDraftKey), isEmpty);
      expect(await db.getString(meetingDraftKey), raw);
      expect(await prefs.getString(oldKey), isNull);
      expect(await db.versions(meetingDraftKey), hasLength(2));
      final stale = storage();
      await stale.getString(meetingDraftKey);
      final next = raw.replaceFirst('草稿', '新稿');
      await db.setString(meetingDraftKey, next);
      expect(await db.versions(meetingDraftKey), hasLength(1));
      await expectLater(stale.remove(meetingDraftKey), throwsFormatException);
      await expectLater(
        stale.setString(meetingDraftKey, raw),
        throwsFormatException,
      );
      await db.rotateKey();
      final broken = storage(fail: true);
      expect(await broken.getString(meetingDraftKey), next);
      await expectLater(broken.remove(meetingDraftKey), throwsStateError);
      expect(await storage().getString(meetingDraftKey), next);
      await db.remove(meetingDraftKey);
      expect(await storage().getString(meetingDraftKey), isNull);
      expect(await db.versions(meetingDraftKey), isEmpty);
      expect(await (await db.open()).query('chunks'), isEmpty);
      await db.setString(meetingDraftKey, raw);
      expect(await storage().getString(meetingDraftKey), raw);
    },
  );
  testWidgets(
    'invalid workflow migration preserves legacy data and corrected replay history',
    (t) async {
      const rule = {
        'trigger': 'build',
        'active': true,
        'threshold': 100000,
        'title': '核对构建',
      };
      const entry = {
        'title': '核对构建',
        'date': '2026-12-18T00:00:00.000',
        'id': 'rule-test',
        'done': false,
      };
      const run = {
        'trigger': 'build',
        'entry': entry,
        'executed': '2026-12-18T09:00:00.000',
        'undone': false,
      };
      String raw(List rules, List runs) => jsonEncode({
        'entries': [entry],
        'workflows': {'rules': rules, 'runs': runs},
      });
      final oldKey = '$name${Agenda.key}';
      final db = await storage().open();
      for (final broken in [
        raw([rule, rule], [run]),
        raw(
          [
            {...rule, 'trigger': 'newUnknownType'},
          ],
          [run],
        ),
        raw([rule], [run, run]),
        raw(
          [rule],
          [
            {
              ...run,
              'entry': {...entry, 'id': null},
            },
          ],
        ),
        raw(
          [rule],
          [
            {...run, 'undone': 'false'},
          ],
        ),
      ]) {
        await prefs.setString(oldKey, broken);
        await expectLater(
          storage().getString(Agenda.key),
          throwsFormatException,
        );
        expect(await prefs.getString(oldKey), broken);
        expect(await db.query('versions'), isEmpty);
        expect(await db.query('chunks'), isEmpty);
      }
      await prefs.setString(oldKey, raw([rule], [run]));
      final agenda = Agenda(storage());
      await agenda.read();
      expect(await prefs.getString(oldKey), isNull);
      final rules = Workflows.load(agenda);
      expect(rules.rules.values.single.automatic, isFalse);
      expect(rules.rules.values.single.remoteBuilds, isFalse);
      expect(rules.runs.single.entry.id, agenda.entries.single.id);
      await rules.undo(agenda, rules.runs.single);
      final reopened = Agenda(storage());
      await reopened.read();
      expect(reopened.entries, isEmpty);
      expect(Workflows.load(reopened).runs.single.undone, isTrue);
    },
  );
  testWidgets(
    'a concurrent legacy edit rolls back both backup and migration before retry',
    (t) async {
      final oldKey = '$name${Agenda.key}';
      final original = Entry('原始', DateTime(2026, 1, 1));
      final changed = jsonEncode([original, Entry('新增', DateTime(2026, 1, 2))]);
      await prefs.setString(oldKey, jsonEncode([original]));
      final api = PersonalStorage(
        name: name,
        legacyPrefix: name,
        beforeCommit: () => prefs.setString(oldKey, changed),
      );
      await expectLater(api.getString(Agenda.key), throwsFormatException);
      expect(await prefs.getString(oldKey), changed);
      expect(await api.versions(Agenda.key), isEmpty);
      expect(await (await api.open()).query('chunks'), isEmpty);
      final recovered = Agenda(storage());
      await recovered.read();
      expect(recovered.entries.map((v) => v.title), ['原始', '新增']);
      expect(await prefs.getString(oldKey), isNull);
      expect((await api.versions(Agenda.key)).map((r) => r.action), [
        'migration',
        'backup',
      ]);
    },
  );
  testWidgets(
    'Beta 13 ledger fixture migrates before refund and restores both records and card balance',
    (t) async {
      // Frozen field set from 7a234c5, independent of the current serializer.
      const raw = '''
    {"items":[
      {"date":"2026-02-01","cents":100000,"category":"工资","note":"样本收入","id":"income"},
      {"date":"2026-02-03","cents":-8000,"category":"购物","note":"样本购物","id":"purchase"}
    ],"budgets":{"2026-02":80000},"positions":[
      {"id":"bank","kind":"asset","name":"储蓄","cents":92000,"date":"2026-02-03","paid":0,"period":1,"anchor":3,"paused":false},
      {"id":"card","kind":"card","name":"信用卡","cents":50000,"date":"2026-02-28","paid":12000,"period":1,"anchor":28,"paused":false}
    ],"history":[]}
    ''';
      await prefs.setString('$name$ledgerKey', raw);
      final api = storage();
      final value = await api.getString(ledgerKey);
      expect(value, raw);
      final original = Book.decode(value!);
      expect(original.netWorth, 54000);
      expect(original.positions.last.outstanding, 38000);
      expect(original.budgets['2026-02'], 80000);
      final old = (await api.versions(ledgerKey)).last;
      expect(old.action, 'backup');
      final updated = Book(
        [
          original.items.first,
          original.items.last.withRefunds([
            Refund(1000, DateTime(2026, 2, 5), arrived: true),
          ]),
        ],
        original.budgets,
        [
          original.positions.first.change(
            balance: 93000,
            date: DateTime(2026, 2, 5),
          ),
          original.positions.last,
        ],
      );
      await api.setString(ledgerKey, jsonEncode(updated));
      final preview = await api.preview(ledgerKey, old.id);
      expect(preview.current, (records: 2, balance: 55000, positions: 2));
      expect(preview.target, (records: 2, balance: 54000, positions: 2));
      await api.restore(preview);
      final restored = Book.decode((await storage().getString(ledgerKey))!);
      expect(restored.netWorth, 54000);
      expect(restored.items.last.netCents, -8000);
      expect(restored.items.last.refunds, isEmpty);
      expect(restored.positions.last.paid, 12000);
    },
  );
  testWidgets(
    'peer cursor and ledger commit together, revocation invalidates preview',
    (t) async {
      final api = storage();
      final local = await api.identity();
      expect((await storage().identity()).public, local.public);
      final other = await DeviceKey.create();
      await api.getString(ledgerKey);
      await api.exchange(Channel(other.public));
      var peer = (await api.peers()).single;
      var remote = Channel(local.public);
      final original = Book([], {});
      if (peer.canSend(local)) {
        final sent = await peer.send(local, original);
        await api.exchange(sent);
        remote = (await remote.receive(
          other,
          original,
          utf8.encode(sent.sent!),
        )).next;
        peer = (await api.peers()).single;
      }
      final packet = await remote.send(other, Book([], {'2026-03': 12000}));
      final review = await peer.receive(
        local,
        original,
        utf8.encode(packet.sent!),
      );
      final raw = jsonEncode(review.merge({'budget:2026-03': true}));
      final fail = storage(fail: true);
      await fail.getString(ledgerKey);
      await expectLater(
        fail.exchange(review.next, ledger: raw),
        throwsStateError,
      );
      expect((await api.peers()).single.cursor, peer.cursor);
      expect(await api.getString(ledgerKey), isNull);
      await api.exchange(review.next, ledger: raw);
      expect((await api.peers()).single.cursor, peer.cursor + 1);
      expect(await api.getString(ledgerKey), raw);
      final pending = await review.next.send(local, Book.decode(raw));
      await api.exchange(pending);
      await api.verifyPeer(pending);
      await expectLater(api.verifyPeer(review.next), throwsFormatException);
      await api.exchange(pending, revoke: true);
      await expectLater(api.verifyPeer(pending), throwsFormatException);
      expect(await api.peers(), isEmpty);
      await expectLater(api.exchange(pending), throwsFormatException);
      await expectLater(
        api.exchange(Channel(other.public)),
        throwsFormatException,
      );
    },
  );
  testWidgets(
    'family approval survives rollback and rejects replacement, revocation and replay',
    (t) async {
      final api = storage();
      final owner = await api.identity(), member = await DeviceKey.create();
      const month = '2026-12';
      final book = Book([], {}).copy(
        households: {
          month: Household(['甲', '乙'], 1000),
        },
      );
      await api.getString(ledgerKey);
      await api.setString(ledgerKey, jsonEncode(book));
      FamilyGrant issue() =>
          FamilyGrant.issue(book, month, '乙', member.public, FamilyRole.editor);
      final old = issue(), g = issue();
      await api.changeGrant(null, next: old);
      await api.changeGrant(old, next: g);
      await expectLater(
        api.changeGrant(old, ledger: jsonEncode(book)),
        throwsFormatException,
      );
      final view = await FamilyView.open(member, await g.invite(owner, book));
      final change = await g.review(
        owner,
        book,
        await view.reply(member, day: '2026-12-01', amount: 120),
      );
      final raw = jsonEncode(change.apply(book));
      final broken = storage(fail: true);
      await broken.getString(ledgerKey);
      await expectLater(broken.changeGrant(g, ledger: raw), throwsStateError);
      expect(await api.getString(ledgerKey), jsonEncode(book));
      final reopened = (await storage().grants(month)).single;
      expect(reopened.id, g.id);
      await api.changeGrant(reopened, ledger: raw);
      expect(await api.grants(month), isEmpty);
      await expectLater(api.changeGrant(g, ledger: raw), throwsFormatException);
      final latest = FamilyGrant.issue(
        Book.decode(raw),
        month,
        '乙',
        member.public,
        FamilyRole.editor,
      );
      await api.changeGrant(null, next: latest);
      await storage().changeGrant(latest);
      await expectLater(
        api.changeGrant(latest, ledger: raw),
        throwsFormatException,
      );
      expect(await storage().getString(ledgerKey), raw);
    },
  );
  testWidgets(
    'failed Android key writes never advance the ledger or retire keys early',
    (t) async {
      final api = storage();
      final messenger = t.binding.defaultBinaryMessenger;
      const channel = MethodChannel('assistant/storage_commit');
      final raw = jsonEncode(Book([], {}));
      await api.getString(ledgerKey);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await expectLater(api.setString(ledgerKey, raw), throwsFormatException);
      await expectLater(api.setString(ledgerKey, raw), throwsFormatException);
      expect(await api.versions(ledgerKey), isEmpty);
      messenger.setMockMethodCallHandler(channel, null);
      await api.setString(ledgerKey, raw);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await expectLater(api.rotateKey(), throwsFormatException);
      expect(await api.lastRotation(), isNull);
      expect(await api.getString(ledgerKey), raw);
      messenger.setMockMethodCallHandler(channel, null);
      final interrupted = PersonalStorage(
        name: name,
        legacyPrefix: name,
        beforeKeyRemoval: () async {
          messenger.setMockMethodCallHandler(channel, (_) async => false);
        },
      );
      expect(await interrupted.rotateKey(), isFalse);
      final db = await api.open();
      expect(await db.query('key_retirements'), hasLength(1));
      messenger.setMockMethodCallHandler(channel, null);
      expect(await api.retryKeyCleanup(), isTrue);
      expect(await db.query('key_retirements'), isEmpty);
      expect(await api.getString(ledgerKey), raw);
    },
    skip: !Platform.isAndroid,
  );
  testWidgets(
    'key rotation preserves old versions, peers and grants across interruption',
    (t) async {
      final api = storage();
      final identity = await api.identity();
      final other = await DeviceKey.create();
      final agenda = Agenda(api);
      await agenda.read();
      await agenda.replace([Entry('first', DateTime(2026, 1, 1))]);
      final old = (await api.versions(Agenda.key)).single.id;
      await agenda.replace([]);
      await api.getString(ledgerKey);
      const month = '2026-01';
      final book = Book([], {}).copy(
        households: {
          month: Household(['A', 'B'], 1000),
        },
      );
      final vault = await Vault.create('rotate test password');
      final sealed = await vault.seal(book);
      await api.setString(ledgerKey, sealed);
      final grant = FamilyGrant.issue(
        book,
        month,
        'B',
        other.public,
        FamilyRole.reader,
      );
      await api.changeGrant(null, next: grant);
      await api.exchange(Channel(other.public));
      await expectLater(storage(fail: true).rotateKey(), throwsStateError);
      expect(await storage().lastRotation(), isNull);
      expect(await storage().getString(ledgerKey), sealed);
      expect(await api.rotateKey(), isTrue);
      expect(await PersonalStorage.secure.read(key: name), isNull);
      expect(await api.rotateKey(), isTrue);
      expect(await PersonalStorage.secure.read(key: '$name.key.1'), isNull);
      await (await api.open()).close();
      final fresh = storage();
      expect(await fresh.lastRotation(), isNotNull);
      expect(await fresh.getString(ledgerKey), sealed);
      expect((await fresh.peers()).single.remote, other.public);
      expect((await fresh.identity()).public, identity.public);
      expect((await fresh.grants(month)).single.id, grant.id);
      await fresh.getString(Agenda.key);
      final plan = await fresh.preview(Agenda.key, old);
      await fresh.restore(plan);
      final restored = Agenda(storage());
      await restored.read();
      expect(restored.entries.single.title, 'first');
    },
  );
  testWidgets(
    'cleanup requires readable history and never retires the active generation',
    (t) async {
      final api = PersonalStorage(
        name: name,
        legacyPrefix: name,
        beforeKeyRemoval: () async => throw StateError('interrupted cleanup'),
      );
      final agenda = Agenda(api);
      await agenda.read();
      await agenda.replace([Entry('first', DateTime(2026, 1, 1))]);
      await agenda.replace([Entry('last', DateTime(2026, 1, 2))]);
      final history = await api.versions(Agenda.key);
      expect(await api.rotateKey(), isFalse);
      await (await api.open()).close();
      final fresh = storage();
      final db = await fresh.open();
      final old = history.last.id;
      final row = (await db.query(
        'chunks',
        where: 'version=?',
        whereArgs: [old],
      )).single;
      await db.delete('chunks', where: 'version=?', whereArgs: [old]);
      expect(await fresh.retryKeyCleanup(), isFalse);
      expect(await PersonalStorage.secure.containsKey(key: name), isTrue);
      await db.insert('chunks', row);
      await db.insert('key_retirements', {'generation': 1});
      expect(await fresh.retryKeyCleanup(), isFalse);
      expect(await PersonalStorage.secure.containsKey(key: name), isTrue);
      expect(
        await PersonalStorage.secure.containsKey(key: '$name.key.1'),
        isTrue,
      );
      await db.delete('key_retirements', where: 'generation=1');
      expect(await fresh.retryKeyCleanup(), isTrue);
      expect(await fresh.retryKeyCleanup(), isTrue);
      expect(await PersonalStorage.secure.containsKey(key: name), isFalse);
      expect(await fresh.versions(Agenda.key), history);
      final recovered = Agenda(fresh);
      await recovered.read();
      expect(recovered.entries.single.title, 'last');
      expect((await fresh.preview(Agenda.key, old)).target.records, 1);
    },
  );
  testWidgets('restore log survives trimming, key rotation and reopen', (
    t,
  ) async {
    final api = storage();
    final agenda = Agenda(api);
    await agenda.read();
    await agenda.replace([Entry('Private subject', DateTime(2026, 1, 1))]);
    await agenda.replace([]);
    final ids = <int>[];
    for (var i = 0; i < 101; i++) {
      final rows = await api.versions(Agenda.key);
      ids.add(rows.first.id);
      await api.restore(await api.preview(Agenda.key, rows[1].id));
    }
    expect(await api.versions(Agenda.key), hasLength(7));
    expect(await api.rotateKey(), isTrue);
    await (await api.open()).close();
    final fresh = storage();
    final events = await fresh.restoreHistory(Agenda.key);
    expect(events, hasLength(100));
    expect(events.map((e) => e.previous), ids.reversed.take(100));
    expect(events.first.source, ids[99]);
    expect(events.first.result, (await fresh.versions(Agenda.key)).first.id);
    expect(await fresh.restoreHistory(ledgerKey), isEmpty);
    expect(await fresh.versions('restore-log:${Agenda.key}'), hasLength(100));
    await t.pumpWidget(
      MaterialApp(
        home: VersionsPage(store: fresh, slot: Agenda.key),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('恢复记录'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('恢复前版本 ${ids.last} · 来源版本 ${ids[99]}'),
      findsOneWidget,
    );
    await t.tap(find.byTooltip('关闭恢复记录'));
    await t.pumpAndSettle();
    expect(find.text('恢复记录'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    await t.pumpAndSettle();
  });
  testWidgets(
    'failed restore leaves no audit and a changed head invalidates the plan',
    (t) async {
      final api = storage();
      final agenda = Agenda(api);
      await agenda.read();
      await agenda.replace([Entry('old', DateTime(2026, 1, 1))]);
      await agenda.replace([]);
      final rows = await api.versions(Agenda.key);
      final interrupted = storage(fail: true);
      await interrupted.getString(Agenda.key);
      final plan = await interrupted.preview(Agenda.key, rows.last.id);
      await expectLater(interrupted.restore(plan), throwsStateError);
      expect(await api.restoreHistory(Agenda.key), isEmpty);
      expect(await api.versions(Agenda.key), rows);
      final preview = await api.preview(Agenda.key, rows.last.id);
      await (await api.open()).rawUpdate(
        'UPDATE chunks SET data=zeroblob(length(data)) WHERE version=?',
        [rows.first.id],
      );
      await expectLater(api.restore(preview), throwsA(anything));
      expect(await api.restoreHistory(Agenda.key), isEmpty);
      expect(await api.versions(Agenda.key), rows);
    },
  );
  testWidgets('restore creates a new revision and rejects a stale preview', (
    t,
  ) async {
    final api = storage();
    final agenda = Agenda(api);
    await agenda.read();
    final date = DateTime(2026, 1, 1);
    await agenda.replace([Entry('first', date)]);
    final id = (await api.versions(Agenda.key)).single.id;
    await agenda.replace([Entry('second', date), Entry('third', date)]);
    final plan = await api.preview(Agenda.key, id);
    expect(plan.current.records, 2);
    expect(plan.target.records, 1);
    await api.restore(plan);
    await expectLater(api.restore(plan), throwsFormatException);
    final versions = await api.versions(Agenda.key);
    expect(versions, hasLength(3));
    expect(versions.first.action, 'restore:$id');
    final opened = Agenda(storage());
    await opened.read();
    expect(opened.entries.single.title, 'first');
    final next = await api.preview(Agenda.key, versions[1].id);
    await opened.replace([]);
    await expectLater(api.restore(next), throwsFormatException);
    expect(
      (await api.restoreHistory(Agenda.key)).single.result,
      versions.first.id,
    );
  });
  testWidgets(
    'old agenda interrupted migration, multi-chunk, stale write and bounded history',
    (t) async {
      final e = Entry('Private entry' * 25000, DateTime(2026, 1, 1));
      final legacy = jsonEncode([e]);
      await prefs.setString('$name${Agenda.key}', legacy);
      await expectLater(
        storage(fail: true).getString(Agenda.key),
        throwsStateError,
      );
      expect(await prefs.getString('$name${Agenda.key}'), legacy);
      final db = await storage().open();
      expect(await db.query('versions'), isEmpty);
      final a = Agenda(storage());
      await a.read();
      expect(a.entries.single.title, e.title);
      expect(await prefs.getString('$name${Agenda.key}'), isNull);
      final chunks = await db.query('chunks');
      expect(chunks.length, greaterThan(2));
      for (final row in chunks) {
        expect(
          utf8.decode(row['data'] as List<int>, allowMalformed: true),
          isNot(contains('Private entry')),
        );
      }
      final stale = Agenda(storage());
      await stale.read();
      await a.replace([Entry('second', e.date)], automation: {'rules': []});
      await expectLater(stale.replace([]), throwsFormatException);
      final full = Agenda(storage(fail: true));
      await full.read();
      await expectLater(full.replace([]), throwsStateError);
      final opened = Agenda(storage());
      await opened.read();
      expect(opened.entries.single.title, 'second');
      expect(opened.workflows, {'rules': []});
      for (var i = 0; i < 9; i++) {
        await opened.replace([Entry('task $i', e.date)]);
      }
      expect(await db.query('versions'), hasLength(7));
      expect(await db.query('chunks'), hasLength(7));
    },
  );
  testWidgets(
    'SQLite full rolls back new chunks and preserves ledger history',
    (t) async {
      final api = storage();
      final date = DateTime(2026, 1, 1);
      String ledger(int balance, int count) => jsonEncode(
        Book(
          [for (var i = 0; i < count; i++) Bill(date, '购物', -1000, '订单 $i')],
          {},
          [Position(FinanceKind.asset, '现金', balance, date)],
        ),
      );
      final initial = ledger(15000, 0);
      final saved = ledger(14000, 1);
      final pending = ledger(13000, 3000);
      expect(await api.getString(ledgerKey), isNull);
      await api.setString(ledgerKey, initial);
      await api.setString(ledgerKey, saved);
      final history = await api.versions(ledgerKey);
      final db = await api.open();
      final before = await db.rawQuery(
        'SELECT version,part FROM chunks ORDER BY version,part',
      );
      final pages = Sqflite.firstIntValue(
        await db.rawQuery('PRAGMA page_count'),
      )!;
      final max = Sqflite.firstIntValue(
        await db.rawQuery('PRAGMA max_page_count'),
      )!;
      try {
        expect(
          Sqflite.firstIntValue(
            await db.rawQuery('PRAGMA max_page_count=$pages'),
          ),
          pages,
        );
        await expectLater(
          api.setString(ledgerKey, pending),
          throwsA(
            isA<DatabaseException>().having(
              (e) => e.toString().toLowerCase(),
              'SQLite full',
              matches(
                RegExp(
                  'database or disk is full|sqlite_full|disk full|code 13',
                ),
              ),
            ),
          ),
        );
      } finally {
        await db.rawQuery('PRAGMA max_page_count=$max');
        await db.close();
      }
      final reopened = storage();
      final check = await reopened.open();
      expect(
        (await check.rawQuery('PRAGMA integrity_check')).single.values.single,
        'ok',
      );
      expect(
        await check.rawQuery(
          'SELECT version,part FROM chunks ORDER BY version,part',
        ),
        before,
      );
      expect(await reopened.getString(ledgerKey), saved);
      expect(await reopened.versions(ledgerKey), history);
      final review = await reopened.preview(ledgerKey, history.last.id);
      expect(review.target.balance, 15000);
      expect(review.current.balance, 14000);
      await reopened.setString(ledgerKey, pending);
      expect(await storage().getString(ledgerKey), pending);
      await expectLater(reopened.restore(review), throwsFormatException);
    },
  );
  testWidgets('book balances, lock retirement, reopen and tamper rejection', (
    t,
  ) async {
    final date = DateTime(2026, 1, 1);
    final book = Book(
      [Bill(date, '购物', -1000, '测试')],
      {},
      [Position(FinanceKind.asset, '现金', 12345, date)],
    );
    final legacy = jsonEncode(book);
    await prefs.setString('$name$ledgerKey', legacy);
    final store = storage();
    final migrated = Book.decode((await store.getString(ledgerKey))!);
    expect(migrated.netWorth, 12345);
    expect(migrated.items.single.cents, -1000);
    final vault = await Vault.create('migration test only');
    final locked = await vault.seal(migrated);
    await store.setString(ledgerKey, locked);
    final db = await store.open();
    expect(await db.query('versions'), hasLength(1));
    final lockId = (await store.versions(ledgerKey)).single.id;
    await store.setString(ledgerKey, await vault.seal(Book([], {})));
    await expectLater(store.preview(ledgerKey, lockId), throwsFormatException);
    final plan = await store.preview(ledgerKey, lockId, vault: vault);
    expect(plan.current.balance, 0);
    expect(plan.target.balance, 12345);
    await store.restore(plan);
    final audit = (await store.restoreHistory(ledgerKey)).single;
    expect(audit.source, lockId);
    expect(audit.previous, plan.head);
    expect(await store.restoreHistory(Agenda.key), isEmpty);
    await db.close();
    final reopened = storage();
    final raw = (await reopened.getString(ledgerKey))!;
    expect(
      (await Vault.open(raw, 'migration test only')).$2.netWorth,
      book.netWorth,
    );
    await expectLater(
      reopened.setString(ledgerKey, legacy),
      throwsFormatException,
    );
    await (await reopened.open()).rawUpdate(
      'UPDATE chunks SET data=zeroblob(length(data))',
    );
    await expectLater(storage().getString(ledgerKey), throwsA(anything));
    expect(await prefs.getString('$name$ledgerKey'), isNull);
  });
}
