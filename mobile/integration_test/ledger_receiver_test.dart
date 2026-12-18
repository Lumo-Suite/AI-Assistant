import 'dart:io';

import 'package:ai_assistant/lan_buttons.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['protected', 'default', 'permitted']) {
    testWidgets('hidden receiver $mode', (t) async {
      final local = await DeviceKey.create(), remote = await DeviceKey.create();
      final loopback = InternetAddress.loopbackIPv4;
      final server = await ServerSocket.bind(loopback, 0);
      final port = server.port;
      await server.close();
      final data = Book([], {});
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => duplexDialog(
                  context,
                  local,
                  Channel(remote.public),
                  data,
                  addressesForDevice: () async => [loopback],
                  allowHidden: mode != 'protected',
                  verify: (_) async {},
                  persist: (_, _) async => fail('no changes expected'),
                ),
                child: const Text('测试'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await t.ensureVisible(find.text(label));
        await t.pumpAndSettle();
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }

      await tap('测试');
      await tap('等待');
      await tap(mode == 'protected' ? '前台持续等待' : '持续等待');
      const option = '本次允许隐藏窗口接收';
      if (mode == 'protected') {
        expect(find.text(option), findsNothing);
      } else {
        expect(find.text(option), findsOneWidget);
        if (mode == 'permitted') await tap(option);
      }
      await t.enterText(find.byType(TextFormField), '$port');
      await t.pumpAndSettle();
      await t.tap(find.text('开始同步'));
      for (
        var n = 0;
        n < 50 && find.textContaining('等待双向连接').evaluate().isEmpty;
        n++
      ) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('等待双向连接'), findsOneWidget);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (mode == 'permitted') {
          final client = LedgerExchange(
            remote,
            Channel(local.public),
            data,
            verify: (_) async {},
            persist: (_, _) async => fail('no changes expected'),
          );
          expect(
            await client.start(connect: (address: loopback, port: port)),
            ExchangeResult.synced,
          );
        } else {
          await expectLater(
            Socket.connect(loopback, port),
            throwsA(isA<SocketException>()),
          );
        }
      } finally {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      if (mode == 'permitted') {
        await t.pump(const Duration(milliseconds: 250));
        expect(find.textContaining('已同步 1 次'), findsOneWidget);
        await t.tap(find.text('取消'));
      }
      await t.pumpAndSettle();
      expect(find.text('局域网双向同步'), findsNothing);
      final released = await ServerSocket.bind(loopback, port);
      await released.close();
    });
  }
}
