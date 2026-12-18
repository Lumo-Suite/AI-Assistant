import 'dart:io';

import 'package:ai_assistant/airport_board.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final client = http.Client();
  try {
    for (final flight in [
      HongKongFlight('HX236', false, 'PVG', args.single),
      HongKongFlight('HU8492', false, 'PVG', args.single),
      HongKongFlight('GK28', false, 'NRT', args.single),
      HongKongFlight('CX252', true, 'LHR', args.single),
    ]) {
      final report = await flight
          .read(client)
          .timeout(const Duration(seconds: 15));
      stdout.writeln(
        '${flight.label} · ${report.headline(flight.date)} · ${report.details(null)} · ${report.published}',
      );
    }
  } finally {
    client.close();
  }
}
