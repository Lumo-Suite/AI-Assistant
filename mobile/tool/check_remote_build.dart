import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/build_feed.dart';
import 'package:ai_assistant/pairing.dart';
import 'package:ai_assistant/transport.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

Future<void> main() async {
  final pair = Pairing.parse(stdin.readLineSync()!);
  final client = Transport(pair);
  final feed = BuildFeed();
  try {
    await client.post('pair', {'code': pair.code});
    for (final expected in ['构建失败', '构建通过']) {
      final id = const Uuid().v4();
      await client.post('build', {'id': id, 'target': 'node', 'enqueue': true});
      final deadline = DateTime.now().add(const Duration(seconds: 25));
      while (true) {
        if (DateTime.now().isAfter(deadline)) throw StateError('build timeout');
        final state = await client.post('status', {});
        final recent = state['recent'] as List;
        if (recent.isEmpty || recent.first['taskId'] != id) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        final latest = recent.first;
        if (latest['status'] != expected) {
          throw StateError('unexpected build status');
        }
        final now = DateTime.now();
        final fresh = feed.update(pair.fingerprint, state, now);
        if (feed.update(pair.fingerprint, state, now)) {
          throw StateError('replayed alert');
        }
        if (expected == '构建失败') {
          if (!fresh ||
              feed.active(now).single.target != 'Node' ||
              !latest['verification'].toString().contains('fixture failed')) {
            throw StateError('missing failure');
          }
        } else {
          if (fresh || feed.active(now).isNotEmpty) {
            throw StateError('stale alert');
          }
          final file = (latest['artifacts'] as List).single;
          final bytes = utf8.encode('verified artifact');
          if (file['path'] != 'dist/index.html' ||
              file['bytes'] != bytes.length ||
              file['sha256'] != sha256.convert(bytes).toString()) {
            throw StateError('artifact mismatch');
          }
        }
        stdout.writeln(expected);
        break;
      }
    }
  } finally {
    client.close();
  }
}
