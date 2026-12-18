import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/personal_storage.dart';
import 'package:ai_assistant/sync_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

const port = int.fromEnvironment('LEDGER_FIXTURE_PORT');
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('paired foreground LAN transfer requires conflict review', (
    t,
  ) async {
    final name = 'test.lan.${DateTime.now().microsecondsSinceEpoch}';
    final store = PersonalStorage(name: name, legacyPrefix: name);
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() async {
      http.close(force: true);
      await (await store.open()).close();
      await deleteDatabase('${await getDatabasesPath()}/$name.db');
      await PersonalStorage.secure.delete(key: name);
      await PersonalStorage.secure.delete(key: '$name.device');
    });
    final local = await store.identity();
    final req = await http.post('127.0.0.1', port, '/');
    req.write(local.public);
    final fixture = jsonDecode(
      await (await req.close()).transform(utf8.decoder).join(),
    );
    var book = Book([
      Bill(DateTime(2026, 12, 18), '购物', -1999, '模拟订单', id: 'order'),
    ], {});
    await store.getString(ledgerKey);
    await store.setString(ledgerKey, jsonEncode(book));
    await store.exchange(Channel(fixture['key']));
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<Book>(
                context,
                MaterialPageRoute(
                  builder: (_) => SyncPage(store: store, book: book),
                ),
              ),
              child: const Text('测试同步'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      final f = find.text(text);
      for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(f, findsOneWidget);
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pump(const Duration(milliseconds: 500));
    }

    await tap('测试同步');
    await tap('局域网接收');
    await t.enterText(find.byType(TextField), fixture['endpoint']);
    await tap('连接');
    await tap('流水 · 冲突');
    expect(find.text('确认同步 · 0/1'), findsOneWidget);
    expect((await store.peers()).single.cursor, 0);
    await tap('采用对方');
    await tap('确认同步 · 1/1');
    await t.pumpAndSettle();
    expect(find.text('测试同步'), findsOneWidget);
    await (await store.open()).close();
    final reopened = PersonalStorage(name: name, legacyPrefix: name);
    expect(
      Book.decode((await reopened.getString(ledgerKey))!).items.single.cents,
      -1234,
    );
    expect((await reopened.peers()).single.cursor, 1);
    book = Book([], {});
    await store.setString(ledgerKey, jsonEncode(book));
    await tap('测试同步');
    debugPrint('ledger fixture: conflict resolved and persisted');
    await tap('局域网发送');
    await tap('开始发送');
    final waiting = find.byWidgetPredicate(
      (w) => w is SelectableText && w.data?.startsWith('等待接收') == true,
    );
    for (var i = 0; i < 100 && waiting.evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final endpoint = t.widget<SelectableText>(waiting).data!.split('\n').last;
    debugPrint('ledger fixture: return listener ready');
    final response = await http.post('127.0.0.1', port, '/return');
    response.write(endpoint);
    final ack = await response.close().timeout(const Duration(seconds: 15));
    expect(ack.statusCode, 204);
    await ack.drain<void>();
    debugPrint('ledger fixture: deletion received by host');
    for (
      var i = 0;
      i < 60 && find.text('已送达，待对方确认合并').evaluate().isEmpty;
      i++
    ) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('已送达，待对方确认合并'), findsOneWidget);
    await tap('关闭');
    await t.pumpAndSettle().timeout(const Duration(seconds: 5));
    expect((await reopened.peers()).single.cursor, 2);
    await t.pageBack();
    await t.pumpAndSettle();
    book = Book([
      Bill(DateTime(2026, 12, 18), '购物', -456, '手机新增', id: 'phone'),
    ], {});
    await store.setString(ledgerKey, jsonEncode(book));
    final connect = await http.post('127.0.0.1', port, '/duplex');
    final target = await (await connect.close()).transform(utf8.decoder).join();
    await tap('测试同步');
    await tap('双向同步');
    await t.enterText(find.byType(TextField), target);
    await tap('本次自动合并无冲突的独立流水');
    await tap('开始同步');
    for (
      var i = 0;
      i < 100 && find.text('已同步 · 本机合并 1 项').evaluate().isEmpty;
      i++
    ) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('已同步 · 本机合并 1 项'), findsOneWidget);
    await tap('关闭');
    await t.pumpAndSettle();
    expect(find.text('测试同步'), findsOneWidget);
    await (await store.open()).close();
    final synced = Book.decode((await reopened.getString(ledgerKey))!);
    expect(synced.items.map((e) => e.id), unorderedEquals(['host', 'phone']));
    expect(synced.items.map((e) => e.cents), unorderedEquals([-345, -456]));
    final pending = (await reopened.peers()).single;
    expect(pending.cursor, 4);
    await reopened.exchange(pending, revoke: true);
    await expectLater(store.verifyPeer(pending), throwsFormatException);
  }, skip: port == 0);
}
