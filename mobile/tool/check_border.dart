import 'dart:io';

import 'package:ai_assistant/border_guide.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final client = http.Client();
  try {
    for (final source in borderSources.values.expand((s) => s.entries)) {
      try {
        final guide = await fetchBorder(client, source.value);
        stdout.writeln(
          '${source.key} · ${guide.updated} · ${guide.paragraphs.length} · ${guide.paragraphs.first.substring(0, 28)}',
        );
        if (args.contains('--full')) {
          stdout.writeln(guide.paragraphs.join('\n\n'));
        }
      } catch (e) {
        stderr.writeln('${source.key} · $e');
        exitCode = 1;
      }
    }
  } finally {
    client.close();
  }
}
