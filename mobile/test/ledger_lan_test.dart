import 'dart:async';
import 'dart:io';

import 'package:ai_assistant/lan_buttons.dart';
import 'package:flutter/material.dart';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DeviceKey a, b;
  final date = DateTime(2026, 12, 18);
  Book book(int n) => Book([Bill(date, '购物', -n, '测试', id: 'bill')], {});
  final empty = Book([], {});
  setUpAll(() async {
    final devices = [await DeviceKey.create(), await DeviceKey.create()]
      ..sort((x, y) => x.public.compareTo(y.public));
    a = devices.first;
    b = devices.last;
  });
  Future<DeltaReview> deliver(
    DeviceKey src,
    Channel packet,
    DeviceKey dst,
    Channel peer,
    Book local,
  ) async {
    final ready = Completer<LanTarget>();
    final sent = LedgerLan(src, packet).offer(
      InternetAddress.loopbackIPv4,
      ready: ready.complete,
      prepare: () async => packet,
    );
    final result = await LedgerLan(
      dst,
      peer,
    ).fetch(await ready.future, (bytes) => peer.receive(dst, local, bytes));
    await sent;
    return result;
  }

  test('only private numeric addresses and high ports enter LAN transfer', () {
    expect(lanTarget('192.168.1.1:49152').port, 49152);
    expect(lanTarget('172.31.0.1:5000').port, 5000);
    for (final value in [
      'https://10.0.0.1:5555',
      '127.0.0.1:2000',
      '8.8.8.8:2000',
      '172.32.0.1:2000',
      '10.0.0.1:80',
      '10.0.0.1:65536',
      'local:5000',
    ]) {
      expect(() => lanTarget(value), throwsFormatException);
    }
  });
  test(
    'TCP round trips retain explicit amount conflict and deletion',
    () async {
      final first = await Channel(b.public).send(a, book(100));
      final received = await deliver(a, first, b, Channel(a.public), empty);
      expect(received.merge({'item:bill': true}).items.single.cents, -100);
      final second = await received.next.send(b, book(200));
      final conflict = await deliver(b, second, a, first, book(300));
      expect(conflict.rows.single.conflict, isTrue);
      expect(() => conflict.merge({}), throwsFormatException);
      expect(conflict.merge({'item:bill': false}).items.single.cents, -300);
      final third = await conflict.next.send(a, empty);
      final deleted = await deliver(a, third, b, second, book(200));
      expect(() => deleted.merge({}), throwsFormatException);
      expect(deleted.merge({'item:bill': true}).items, isEmpty);
    },
  );
  test('wrong receiver never prepares data', () async {
    final ready = Completer<LanTarget>();
    var prepares = 0;
    final sender = LedgerLan(a, Channel(b.public));
    final sent = expectLater(
      sender.offer(
        InternetAddress.loopbackIPv4,
        ready: ready.complete,
        prepare: () async {
          prepares++;
          return Channel(b.public).send(a, book(1));
        },
      ),
      throwsFormatException,
    );
    final other = await DeviceKey.create();
    await expectLater(
      LedgerLan(
        other,
        Channel(a.public),
      ).fetch(await ready.future, (_) => throw StateError('unexpected packet')),
      throwsFormatException,
    );
    await sent;
    expect(prepares, 0);
  });
  test('cancel closes the single use listener before pairing', () async {
    final server = LedgerLan(a, Channel(b.public));
    final ready = Completer<LanTarget>();
    final sent = expectLater(
      server.offer(
        InternetAddress.loopbackIPv4,
        ready: ready.complete,
        prepare: () => throw StateError('unexpected prepare'),
      ),
      throwsStateError,
    );
    final target = await ready.future;
    server.close();
    await sent;
    await expectLater(
      Socket.connect(target.address, target.port),
      throwsA(isA<SocketException>()),
    );
  });
  testWidgets('phone rejects public host and closes transfer on background', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var accepted = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Wrap(
              children: lanButtons(
                ctx,
                b,
                Channel(a.public),
                busy: false,
                run: (task) => task(),
                prepare: () => throw StateError('unexpected send'),
                preview: (_) => throw StateError('unexpected packet'),
                accept: (_) async {
                  accepted = true;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('局域网接收'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'example.com:4455');
    await t.tap(find.text('连接'));
    await t.pumpAndSettle();
    expect(find.text('请核对局域网地址和端口'), findsOneWidget);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await t.pumpAndSettle();
    expect(find.text('接收加密账本'), findsNothing);
    expect(accepted, isFalse);
    expect(t.takeException(), isNull);
  });
  test(
    'lost connection after preparing a large delta permits identical retry',
    () async {
      final ready = Completer<LanTarget>();
      final data = Book([
        for (var i = 0; i < 1800; i++)
          Bill(date, '购物', -10, '测试$i', id: 'bill-$i'),
      ], {});
      final packet = await Channel(b.public).send(a, data);
      expect(packet.sent!.length, greaterThan(65536));
      final sender = LedgerLan(a, packet);
      final sending = expectLater(
        sender.offer(
          InternetAddress.loopbackIPv4,
          ready: ready.complete,
          prepare: () async {
            sender.close();
            return packet;
          },
        ),
        throwsFormatException,
      );
      final peer = Channel(a.public);
      await expectLater(
        LedgerLan(
          b,
          peer,
        ).fetch(await ready.future, (bytes) => peer.receive(b, empty, bytes)),
        throwsFormatException,
      );
      await sending;
      final received = await deliver(a, packet, b, peer, empty);
      expect(received.rows, hasLength(1800));
      expect(received.next.cursor, 1);
    },
  );
}
