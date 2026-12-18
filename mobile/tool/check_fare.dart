import 'package:ai_assistant/airfare.dart';
import 'package:http/http.dart' as http;

import 'dart:io';

Future<void> main(List<String> args) async {
  final route = FareRoute(args[0], args[1], args[2], null);
  final client = http.Client();
  try {
    final result = await route
        .read(client)
        .timeout(const Duration(seconds: 15));
    stdout.writeln(
      '${route.label} · ${result?.label ?? "无报价"} · ${result?.times ?? ""}',
    );
  } finally {
    client.close();
  }
}
