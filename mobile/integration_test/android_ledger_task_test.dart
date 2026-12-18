import 'dart:async';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android scheduler initiates paired exchange in a separate worker',
    (t) async {
      final db = PersonalStorage();
      final path = '${await getDatabasesPath()}/${db.name}.db';
      expect(
        await databaseExists(path),
        isFalse,
        reason: 'Requires an empty disposable emulator',
      );
      expect(await db.getString(ledgerKey), isNull);
      final local = await db.identity();
      final host = await DeviceKey.create();
      await db.exchange(Channel(host.public));
      var peer = Channel(local.public);
      final ready = Completer<LanTarget>();
      final session = LedgerExchange(
        host,
        peer,
        Book([
          Bill(DateTime(2026, 12, 18), '购物', -670, '隔离测试', id: 'host'),
        ], {}),
        autoMerge: true,
        verify: (p) async => expect(p.cursor, peer.cursor),
        persist: (p, b) async => peer = p,
      );
      try {
        final result = session.start(
          listen: (await lanAddresses()).first,
          ready: ready.complete,
        );
        final target = await ready.future;
        await db.setLedgerSchedule(
          host.public,
          '${target.address.address}:${target.port}',
        );
        await scheduleLedger(true);
        stdout.writeln('ledger worker scheduled');
        expect(await result, ExchangeResult.synced);
        for (
          var i = 0;
          i < 20 && (await db.ledgerSchedule())?.status == '等待同步';
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect((await db.ledgerSchedule())!.status, contains('已同步'));
        expect(
          Book.decode((await db.getString(ledgerKey))!).items.single.id,
          'host',
        );
        expect((await db.peers()).single.cursor, peer.cursor);
      } finally {
        session.close();
        await scheduleLedger(false);
        await (await db.open()).close();
        await deleteDatabase(path);
        await PersonalStorage.secure.delete(key: db.name);
        await PersonalStorage.secure.delete(key: '${db.name}.device');
      }
    },
    skip:
        !Platform.isAndroid ||
        !const bool.fromEnvironment('ISOLATED_LEDGER_TASK'),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
