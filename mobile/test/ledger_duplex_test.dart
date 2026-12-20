import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DeviceKey a, b;
  final day = DateTime(2026, 12, 18);
  Book book([String? id, int cents = 100]) =>
      Book([if (id != null) Bill(day, '购物', -cents, '样本', id: id)], {});
  setUpAll(() async {
    final devices = [await DeviceKey.create(), await DeviceKey.create()]
      ..sort((x, y) => x.public.compareTo(y.public));
    a = devices.first;
    b = devices.last;
  });
  LedgerExchange session(
    DeviceKey local,
    Channel channel,
    Book data, {
    bool auto = true,
  }) => LedgerExchange(
    local,
    channel,
    data,
    autoMerge: auto,
    verify: (_) async {},
    persist: (_, _) async {},
  );
  Future<List<ExchangeResult>> run(
    LedgerExchange host,
    LedgerExchange client,
  ) async {
    final ready = Completer<LanTarget>();
    final first = host.start(
      listen: InternetAddress.loopbackIPv4,
      ready: ready.complete,
    );
    final second = client.start(connect: await ready.future);
    return Future.wait([first, second]);
  }

  test(
    'two-way merge and idle reconnect do not duplicate or advance',
    () async {
      final left = session(a, Channel(b.public), book('a'));
      final right = session(b, Channel(a.public), book('b'));
      expect(await run(right, left), everyElement(ExchangeResult.synced));
      for (final side in [left, right]) {
        expect(side.book.items.map((e) => e.id), unorderedEquals(['a', 'b']));
        expect(side.peer.cursor, 2);
        expect(side.merged, 1);
      }
      final again = session(a, left.peer, left.book);
      expect(
        await run(again, session(b, right.peer, right.book)),
        everyElement(ExchangeResult.synced),
      );
      expect(again.peer.cursor, 2);
    },
  );
  test(
    'conflicts, deletion and manual mode stop before any incoming commit',
    () async {
      for (final mode in ['conflict', 'delete', 'manual', 'budget']) {
        var source = Channel(b.public), target = Channel(a.public);
        if (mode == 'delete') {
          target = await target.sendForTest(b, a, book('a'));
          source = Channel(b.public, cursor: 2, hashes: target.hashes);
        }
        final left = session(
          a,
          source,
          mode == 'delete'
              ? book()
              : mode == 'budget'
              ? Book([], {'2026-12': 300})
              : book('a'),
        );
        final right = session(
          b,
          target,
          mode == 'conflict' || mode == 'delete'
              ? book('a', mode == 'delete' ? 100 : 500)
              : book(),
          auto: mode != 'manual',
        );
        expect(await run(left, right), [
          ExchangeResult.reviewThere,
          ExchangeResult.reviewHere,
        ]);
        expect(right.peer.cursor, target.cursor);
        expect(right.pending!.rows.single.conflict, mode == 'conflict');
        expect(right.merged, 0);
      }
    },
  );
  test('background merge stops before removing financial evidence and resumes after review', () async {
    final plain = book('a');
    final bill = plain.items.single;
    for (final original in [
      bill.withRefunds([Refund(40, day, arrived: true)]),
      bill.withVoucher(Voucher('INV-12', day, '商户')),
      bill.withProofs([StatementProof('proof', day, '已对账', '流水号')]),
      Bill(day, '购物', -100, '样本', id: 'a', reference: '参考号'),
    ]) {
      final baseline = Book([original], {});
      final sent = await Channel(b.public).send(a, baseline);
      final received = await Channel(a.public)
          .receive(b, baseline, utf8.encode(sent.sent!));
      final left = session(a, sent, baseline);
      final right = session(b, received.next, plain);
      expect(await run(left, right), [
        ExchangeResult.reviewHere,
        ExchangeResult.reviewThere,
      ]);
      expect(left.peer.cursor, 1);
      expect(left.merged, 0);
      expect(left.book, same(baseline));
      final pending = left.pending!;
      expect(pending.rows.single.conflict, isFalse);
      expect(() => pending.merge({}), throwsFormatException);
      expect(
        jsonEncode(pending.merge({'item:a': false})),
        jsonEncode(baseline),
      );
      final accepted = pending.merge({'item:a': true});
      expect(jsonEncode(accepted), jsonEncode(plain));
      final resumed = session(a, pending.next, accepted);
      expect(
        await run(resumed, session(b, right.peer, plain)),
        everyElement(ExchangeResult.synced),
      );
      expect(resumed.peer.cursor, 2);
    }
  });
  test(
    'resume pending packet and deliver fresh edits after response',
    () async {
      final packet = await Channel(b.public).send(a, book('a'));
      final left = session(a, packet, book('a', 200));
      final right = session(b, Channel(a.public), book('b'));
      expect(await run(left, right), everyElement(ExchangeResult.synced));
      expect(right.book.items.singleWhere((e) => e.id == 'a').cents, -200);
      expect(left.peer.cursor, 3);
      expect(right.peer.cursor, 3);
    },
  );
  final loopback = InternetAddress.loopbackIPv4;
  Future<int> unusedPort() async {
    final server = await ServerSocket.bind(loopback, 0);
    final port = server.port;
    await server.close();
    return port;
  }

  test(
    'receiver reopens after lost connection, syncs and stops at conflict',
    () async {
      final receiver = LedgerReceiver(session(b, Channel(a.public), book()));
      addTearDown(receiver.close);
      final signals = StreamController<LanTarget>();
      final ready = StreamIterator(signals.stream);
      final port = await unusedPort();
      final done = receiver.listen(loopback, port, ready: signals.add);
      expect(await ready.moveNext(), isTrue);
      final socket = await Socket.connect(loopback, port);
      await socket.first;
      socket.destroy();
      expect(await ready.moveNext(), isTrue);
      expect(receiver.interruptions, 1);
      final client = session(a, Channel(b.public), book('a'));
      expect(await client.start(connect: ready.current), ExchangeResult.synced);
      expect(await ready.moveNext(), isTrue);
      expect(receiver.rounds, 1);
      expect(receiver.session.book.items.single.id, 'a');
      final other = session(a, client.peer, Book([], {'2026-12': 1000}));
      expect(
        await other.start(connect: ready.current),
        ExchangeResult.reviewThere,
      );
      expect(await done, ExchangeResult.reviewHere);
      expect(receiver.session.pending, isNotNull);
      expect(receiver.session.book.items.single.id, 'a');
      await ready.cancel();
      await signals.close();
    },
  );
  test('receiver closes on expiry and explicit cancellation', () async {
    for (final stop in [false, true]) {
      final receiver = LedgerReceiver(session(b, Channel(a.public), book()));
      final port = await unusedPort();
      var attempts = 0;
      final result = await receiver
          .listen(
            loopback,
            port,
            duration: stop
                ? const Duration(hours: 8)
                : const Duration(milliseconds: 150),
            ready: (_) {
              attempts++;
              if (stop) scheduleMicrotask(receiver.close);
            },
          )
          .timeout(const Duration(seconds: 3));
      expect(result, isNull);
      expect(attempts, 1);
      final replacement = await ServerSocket.bind(loopback, port);
      await replacement.close();
    }
  });
  test('receiver checks revocation before retrying lost stream', () async {
    var revoked = false;
    final receiver = LedgerReceiver(
      LedgerExchange(
        b,
        Channel(a.public),
        book(),
        verify: (_) async {
          if (revoked) throw const FormatException('撤权');
        },
        persist: (_, _) async => fail('unexpected persist'),
      ),
    );
    final port = await unusedPort();
    final ready = Completer<LanTarget>();
    final done = expectLater(
      receiver.listen(loopback, port, ready: ready.complete),
      throwsA(isA<FormatException>().having((e) => e.message, 'reason', '撤权')),
    );
    await ready.future;
    final socket = await Socket.connect(loopback, port);
    await socket.first;
    revoked = true;
    socket.destroy();
    await done;
    expect(receiver.interruptions, 1);
  });
  test('mismatched pairing cannot persist anything', () async {
    final wrong = await DeviceKey.create();
    final left = session(a, Channel(b.public), book('a'));
    final right = session(wrong, Channel(a.public), book('b'));
    await expectLater(run(left, right), throwsFormatException);
    expect([left.peer.cursor, right.peer.cursor], [0, 0]);
  });
  test('revocation after local checkpoint prevents data delivery', () async {
    var revoked = false;
    late Channel saved;
    final left = LedgerExchange(
      a,
      Channel(b.public),
      book('a'),
      autoMerge: true,
      verify: (_) async {
        if (revoked) throw const FormatException('此设备已撤权');
      },
      persist: (channel, _) async {
        saved = channel;
        revoked = true;
      },
    );
    final right = session(b, Channel(a.public), book());
    await expectLater(run(left, right), throwsFormatException);
    expect(saved.cursor, 1);
    expect(right.peer.cursor, 0);
    expect(right.book.items, isEmpty);
    await expectLater(
      LedgerExchange(
        a,
        saved,
        book('a'),
        verify: left.verify,
        persist: left.persist,
      ).start(listen: InternetAddress.loopbackIPv4),
      throwsFormatException,
    );
  });
  test(
    'cancel after persisting outgoing delta resumes the same sequence',
    () async {
      late LedgerExchange left;
      late Channel saved;
      left = LedgerExchange(
        a,
        Channel(b.public),
        book('a'),
        verify: (_) async {},
        persist: (channel, _) async {
          saved = channel;
          left.close();
        },
      );
      final right = session(b, Channel(a.public), book());
      await expectLater(run(left, right), throwsFormatException);
      expect(right.peer.cursor, 0);
      final retry = session(a, saved, book('a'));
      final receiver = session(b, right.peer, right.book);
      expect(await run(retry, receiver), everyElement(ExchangeResult.synced));
      expect(retry.peer.sent, saved.sent);
      expect(receiver.peer.cursor, 1);
      expect(receiver.book.items.single.id, 'a');
    },
  );
}

extension on Channel {
  Future<Channel> sendForTest(
    DeviceKey here,
    DeviceKey there,
    Book data,
  ) async {
    final first = await Channel(here.public).send(there, data);
    final received = await receive(
      here,
      data,
      Uint8List.fromList(utf8.encode(first.sent!)),
    );
    return received.next.send(here, data);
  }
}
