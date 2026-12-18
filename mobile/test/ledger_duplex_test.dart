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
              ? Book([], {'购物': 300})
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
