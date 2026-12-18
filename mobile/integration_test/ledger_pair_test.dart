import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

const port = int.fromEnvironment('PAIR_TEST_PORT');
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android and iOS independently persist a duplex exchange',
    (tester) async {
      final apple = Platform.isIOS;
      final name = 'test.pair.${DateTime.now().microsecondsSinceEpoch}';
      final db = PersonalStorage(name: name, legacyPrefix: name);
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() async {
        client.close(force: true);
        await (await db.open()).close();
        await deleteDatabase('${await getDatabasesPath()}/$name.db');
        await PersonalStorage.secure.delete(key: name);
        await PersonalStorage.secure.delete(key: '$name.device');
      });
      Future<String> meet(String path, String value) async {
        final req = await client.post(
          apple ? '127.0.0.1' : '10.0.2.2',
          port,
          '/$path',
        );
        req.write(value);
        final response = await req.close().timeout(const Duration(minutes: 3));
        expect(response.statusCode, 200);
        return response.transform(utf8.decoder).join();
      }

      final identity = await db.identity();
      final remote = await meet(apple ? 'ios' : 'android', identity.public);
      await identity.derive(remote);
      await db.getString(ledgerKey);
      final original = Book([
        Bill(
          DateTime(2026, 12, 18),
          '购物',
          apple ? -350 : -670,
          'test',
          id: apple ? 'ios' : 'android',
        ),
      ], {});
      await db.setString(ledgerKey, jsonEncode(original));
      await db.exchange(Channel(remote));
      for (var i = 0; i < 2; i++) {
        final book = Book.decode((await db.getString(ledgerKey))!);
        final exchange = LedgerExchange(
          identity,
          (await db.peers()).single,
          book,
          autoMerge: true,
          verify: (p) => db.verifyPeer(p, checkLedger: true),
          persist: (next, updated) => db.exchange(
            next,
            ledger: updated == null ? null : jsonEncode(updated),
          ),
        );
        final result = apple
            ? await exchange.start(
                listen: (await lanAddresses()).first,
                ready: (target) => unawaited(
                  meet('listen$i', '${target.address.address}:${target.port}'),
                ),
              )
            : await exchange.start(
                connect: lanTarget(await meet('connect$i', '')),
              );
        expect(result, ExchangeResult.synced);
        expect(exchange.merged, i == 0 ? 1 : 0);
        await (await db.open()).close();
        final check = PersonalStorage(name: name, legacyPrefix: name);
        final recovered = Book.decode((await check.getString(ledgerKey))!);
        expect(
          recovered.items.map((e) => e.id),
          unorderedEquals(['ios', 'android']),
        );
        expect(
          recovered.items.map((e) => e.cents),
          unorderedEquals([-350, -670]),
        );
        expect((await check.peers()).single.cursor, 2);
      }
      final peer = (await db.peers()).single;
      await db.exchange(peer, revoke: true);
      await expectLater(db.verifyPeer(peer), throwsFormatException);
    },
    skip: port == 0,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
