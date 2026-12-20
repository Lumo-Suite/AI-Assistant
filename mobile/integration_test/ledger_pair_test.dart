import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:ai_assistant/sync_page.dart';
import 'package:flutter/material.dart'
    show
        MaterialApp,
        MaterialPageRoute,
        SizedBox,
        GlobalKey,
        NavigatorState,
        FilledButton;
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
      final sender = (await db.peers()).single.canSend(identity);
      Future<Book?> decide(DeltaReview review, {String? choice}) async {
        final nav = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: nav, home: const SizedBox()),
        );
        final result = nav.currentState!.push<Book>(
          MaterialPageRoute(builder: (_) => DeltaPage(review: review)),
        );
        await tester.pumpAndSettle();
        expect(find.text('确认同步 · 0/1'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.byWidgetPredicate((w) => w is FilledButton),
              )
              .onPressed,
          isNull,
        );
        if (choice == null) {
          await tester.pageBack();
        } else {
          await tester.tap(find.text(choice));
          await tester.pumpAndSettle();
          expect(
            find.text(choice == '保留本机' ? '确认后保留本机 · ¥-12.34' : '确认后删除本机流水'),
            findsOneWidget,
          );
          await tester.tap(find.text('确认同步 · 1/1'));
        }
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        return result;
      }

      for (var i = 0; i < 7; i++) {
        if (i == 2 || i == 5 && sender) {
          final before = Book.decode((await db.getString(ledgerKey))!);
          final edit = before.copy(
            items: [
              before.items.singleWhere((e) => e.id == 'android'),
              if (i == 2)
                Bill(
                  DateTime(2026, 12, 18),
                  '购物',
                  sender ? -1999 : -1234,
                  'test',
                  id: 'ios',
                ),
            ],
          );
          await db.setString(ledgerKey, jsonEncode(edit));
        }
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
        final reviewing = i == 2 || i == 3 || i == 5;
        if (reviewing) {
          expect(
            result,
            sender ? ExchangeResult.reviewThere : ExchangeResult.reviewHere,
          );
          expect(exchange.merged, 0);
          expect(await db.getString(ledgerKey), jsonEncode(book));
          if (!sender) {
            final review = exchange.pending!;
            final row = review.rows.single;
            expect(row.name, 'item:ios');
            expect(row.local['cents'], -1234);
            expect(row.conflict, i != 5);
            if (i == 5) {
              expect(row.remote, isNull);
            } else {
              expect(row.remote['cents'], -1999);
            }
            final selected = await decide(
              review,
              choice: switch (i) {
                3 => '保留本机',
                5 => '接受删除',
                _ => null,
              },
            );
            if (i == 2) {
              expect(selected, isNull);
            } else {
              expect(selected, isNotNull);
              await db.exchange(review.next, ledger: jsonEncode(selected));
            }
          }
        } else {
          expect(result, ExchangeResult.synced);
          expect(exchange.merged, i == 0 || i == 4 && sender ? 1 : 0);
        }
        await (await db.open()).close();
        final check = PersonalStorage(name: name, legacyPrefix: name);
        final recovered = Book.decode((await check.getString(ledgerKey))!);
        expect(recovered.items, hasLength(i >= 5 ? 1 : 2));
        expect(
          recovered.items.singleWhere((e) => e.id == 'android').cents,
          -670,
        );
        if (i < 5) {
          expect(
            recovered.items.singleWhere((e) => e.id == 'ios').cents,
            i < 2
                ? -350
                : sender && i < 4
                ? -1999
                : -1234,
          );
        }
        final cursor = (await check.peers()).single.cursor;
        expect(cursor, [2, 2, sender ? 3 : 2, 3, 4, 5, 5][i]);
        stdout.writeln(
          '${Platform.operatingSystem} round $i, cursor $cursor, $result',
        );
      }
      final peer = (await db.peers()).single;
      await db.exchange(peer, revoke: true);
      await expectLater(db.verifyPeer(peer), throwsFormatException);
    },
    skip: port == 0,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
