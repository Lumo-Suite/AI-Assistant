import 'dart:io';

import 'package:ai_assistant/hk_traffic.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  final client = http.Client();
  try {
    final rows = await fetchTraffic(client);
    for (final r in rows) {
      stdout.writeln('${r.hongKongTime} · ${r.route} · ${r.minutes} 分钟');
    }
  } finally {
    client.close();
  }
}
