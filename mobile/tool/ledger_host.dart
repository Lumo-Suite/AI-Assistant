import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/ledger_lan.dart';
import 'package:flutter_test/flutter_test.dart';

// Run with flutter test tool/ledger_host.dart --dart-define=SIMULATOR=...
void main() {
  test(
    'simulator receives from host and resolves conflicting amounts',
    () async {
      const simulator = String.fromEnvironment('SIMULATOR');
      expect(simulator, isNotEmpty);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final address = (await lanAddresses()).first;
      final root = Platform.environment['FLUTTER_ROOT'];
      final child = await Process.start(
        root == null ? 'flutter' : '$root/bin/flutter',
        [
          'test',
          '--no-pub',
          'integration_test/ledger_lan_test.dart',
          '-d',
          simulator,
          '--dart-define=LEDGER_FIXTURE_PORT=${server.port}',
          '-r',
          'expanded',
        ],
      );
      addTearDown(() => child.kill());
      child.stdout.transform(utf8.decoder).listen(stdout.write);
      child.stderr.transform(utf8.decoder).listen(stderr.write);
      Future<void> serve() async {
        late DeviceKey host;
        late Channel packet;
        final original = Book([
          Bill(DateTime(2026, 12, 18), '购物', -1234, '模拟订单', id: 'order'),
        ], {});
        await for (final request in server) {
          expect(request.method, 'POST');
          final remote = await utf8.decoder.bind(request).join();
          if (request.uri.path == '/duplex') {
            final exchange = LedgerExchange(
              host,
              packet,
              Book([
                Bill(DateTime(2026, 12, 18), '购物', -345, '电脑新增', id: 'host'),
              ], {}),
              autoMerge: true,
              verify: (peer) async => expect(peer.cursor, packet.cursor),
              persist: (peer, _) async => packet = peer,
            );
            final result = await exchange.start(
              listen: address,
              ready: (endpoint) {
                request.response.write(
                  '${endpoint.address.address}:${endpoint.port}',
                );
                unawaited(request.response.close());
              },
            );
            expect(result, ExchangeResult.synced);
            expect(
              exchange.book.items.map((e) => e.id),
              unorderedEquals(['host', 'phone']),
            );
            expect(packet.cursor, 4);
            stdout.writeln('Host: verified both items and cursor 4');
            return;
          }
          if (request.uri.path == '/return') {
            stdout.writeln('Host: receiving reverse transfer');
            final target = lanTarget(remote);
            expect(target.address.address, address.address);
            final update = await LedgerLan(
              host,
              packet,
            ).fetch(target, (bytes) => packet.receive(host, original, bytes));
            expect(update.rows.single.remote, isNull);
            expect(() => update.merge({}), throwsFormatException);
            expect(update.merge({'item:order': true}).items, isEmpty);
            expect(update.next.cursor, 2);
            packet = update.next;
            request.response.statusCode = 204;
            await request.response.close();
            stdout.writeln('Host: verified deletion and responded');
            continue;
          }
          expect(base64Url.decode(remote), hasLength(32));
          final channel = Channel(remote);
          host = await DeviceKey.create();
          for (
            var attempt = 0;
            !channel.canSend(host) && attempt < 2048;
            attempt++
          ) {
            host = await DeviceKey.create();
          }
          expect(channel.canSend(host), isTrue);
          packet = await channel.send(host, original);
          final transport = LedgerLan(host, channel);
          addTearDown(transport.close);
          await transport.offer(
            address,
            ready: (endpoint) {
              request.response.write(
                jsonEncode({
                  'key': host.public,
                  'endpoint': '${endpoint.address.address}:${endpoint.port}',
                }),
              );
              unawaited(request.response.close());
            },
            prepare: () async => packet,
          );
        }
        fail('missing return transfer');
      }

      await Future.wait([
        serve(),
        child.exitCode.then((code) => expect(code, 0)),
      ], eagerError: true);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
