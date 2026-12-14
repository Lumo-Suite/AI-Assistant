import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/transport.dart';
import 'package:ai_assistant/pairing.dart';
import 'package:uuid/uuid.dart';

class LocalPair implements Pairing {
  LocalPair(this.origin, this.code, this.fingerprint);
  @override
  final String origin;
  @override
  final String code;
  @override
  final String fingerprint;
}

Future<void> main() async {
  final fixture = await Process.start('node', ['tool/pairing_fixture.mjs']);
  fixture.stderr.listen(stderr.add);
  try {
    final url = await fixture.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 10));
    final parsed = Pairing.parse(url.replaceFirst('127.0.0.1', '10.0.0.1'));
    final origin = Uri.parse(url).origin;
    final invalid = Transport(LocalPair(origin, parsed.code, '0' * 64));
    try {
      await invalid.post('pair', {'code': parsed.code});
      throw StateError('wrong certificate accepted');
    } on HandshakeException {
      /* expected */
    } finally {
      invalid.close();
    }
    final client = Transport(
      LocalPair(origin, parsed.code, parsed.fingerprint),
    );
    try {
      await client.post('pair', {'code': parsed.code});
      try {
        await client.post('verify', {'id': const Uuid().v4()});
        throw StateError('verification available');
      } on RemoteError catch (e) {
        if (!e.message.contains('不可用')) rethrow;
      }
      for (final text in ['旅行', '继续']) {
        final body = {'id': const Uuid().v4(), 'text': text};
        await client.post('start', body);
        await client.post('start', body);
        var state = await client.post('status', {});
        for (int n = 0; n < 200 && state['status'] == '执行中'; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          state = await client.post('status', {});
        }
        if (state['personal'] != true ||
            state['status'] != '已完成' ||
            state['result'] != '回复$text') {
          throw StateError(
            'unexpected status: ${state['status']} result: ${state['result']}',
          );
        }
      }
      stdout.writeln(
        'TLS, pairing, isolation, duplicate submission and two DSH turns passed',
      );
    } finally {
      client.close();
    }
  } finally {
    fixture.stdin.writeln('close');
    await fixture.stdin.close();
    await fixture.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        fixture.kill();
        return 1;
      },
    );
  }
}
