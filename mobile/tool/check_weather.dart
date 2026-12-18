import 'dart:io';

import 'package:ai_assistant/travel_weather.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  final client = http.Client();
  try {
    final city = (await findCities(
      client,
      '东京',
    )).firstWhere((c) => c.code == 'JP' && c.zone == 'Asia/Tokyo');
    final days = await getForecast(client, city);
    stdout.writeln(
      '${city.label} · ${days.first.date} 至 ${days.last.date} · ${days.length} 天 · ${clothing(days)}',
    );
  } finally {
    client.close();
  }
}
