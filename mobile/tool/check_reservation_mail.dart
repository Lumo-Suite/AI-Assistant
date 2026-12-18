import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/reservation_mail.dart';

void main() {
  test('Schema.org public reservation samples', () async {
    final text = await File(const String.fromEnvironment('SCHEMA_EXAMPLES'))
        .readAsString();
    for (final entry in {
      '0178': LegKind.rail,
      '0181': LegKind.flight,
      '0183': LegKind.hotel,
      '0184': LegKind.rental,
      '0185': LegKind.transfer,
    }.entries) {
      final part = text
          .split('TYPES: #eg-${entry.key}')[1]
          .split('TYPES:')
          .first;
      final html = part.substring(part.indexOf('<script'));
      final bytes = utf8.encode(
        'Subject: Schema sample\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n$html',
      );
      final d = emlDrafts(bytes).single;
      if (d.kind != entry.value ||
          d.fields['订单号']!.isEmpty ||
          d.state != LegState.booked) {
        throw StateError('Unexpected reservation');
      }
      if (d.kind == LegKind.rail || d.kind == LegKind.transfer) {
        if (d.warning == null) throw StateError('Missing warning');
      } else {
        final leg = Leg(d.kind, d.state, d.fields);
        if (leg.kind == LegKind.flight &&
            (leg.route != 'SFO → JFK' ||
                leg.end.difference(leg.start).inMinutes != 435)) {
          throw StateError('Unexpected route or time');
        }
      }
      stdout.writeln(
        [
          entry.key,
          d.kind.label,
          d.fields['名称'],
          d.warning ?? 'OK',
        ].join(' · '),
      );
    }
  });
}
