import 'dart:io';

import 'package:ai_assistant/rental_inventory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  for (final city in RentalCity.values) {
    test('Getaround ${city.name} public inventory', () async {
      final client = http.Client();
      addTearDown(client.close);
      final data = await fetchRentals(client, city);
      expect(data.current(DateTime.now()), isTrue);
      expect(data.cars, isNotEmpty);
      expect(
        data.cars.every(
          (c) => c.web.host == 'getaround.com' && c.daily > 0 && c.city == city,
        ),
        isTrue,
      );
      stdout.writeln(
        '${city.label} · ${data.stamp.toIso8601String()} · ${data.cars.length} cars · ${data.filter(automatic: true).length} automatic · ${data.cars.first.average}',
      );
    }, timeout: const Timeout(Duration(seconds: 90)));
  }
}
