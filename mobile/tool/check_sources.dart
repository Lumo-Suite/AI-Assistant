import 'dart:io';

import 'package:ai_assistant/source_reader.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  final client = http.Client();
  try {
    for (final url in [
      'https://www.federalreserve.gov/feeds/press_all.xml',
      'https://www.rfc-editor.org/rfcatom.xml',
      'https://www.federalreserve.gov/monetarypolicy.htm',
    ]) {
      final result = await readSource(client, sourceUri(url), []);
      final item = result.rows.first;
      if (item.title.isEmpty ||
          !result.page && item.published.isEmpty ||
          sourceUri(item.link).host != sourceUri(url).host) {
        throw StateError('来源缺少标题、日期或有效链接');
      }
      stdout.writeln(
        '${result.rows.length} · ${item.title} · ${item.published} · ${item.link}',
      );
    }
  } finally {
    client.close();
  }
}
