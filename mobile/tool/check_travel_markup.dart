import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/reservation_mail.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const revision = '5308fb34ade9f1d14b24f83ab42fd96615198f92';
  const cases = {
    'google-flight-reservation-microdata': ['UA110 SFO JFK'],
    'ib-microdata': ['IB8588 MAD LEI'],
    'os-two-leg-invalid-microdata': ['OS232 TXL VIE', 'OS225 VIE TXL'],
    'lh-invalid-microdata': [
      'LH2029 TXL MUC',
      'LH2218 MUC TLS',
      'LH2221 TLS MUC',
      'LH2054 MUC TXL',
    ],
    'lh-more-invalid-microdata': ['LH2724 MUC TXL'],
  };
  for (final entry in cases.entries) {
    test('KDE KItinerary · ${entry.key}', () async {
      final response = await Process.run('curl', [
        '--fail',
        '--silent',
        '--show-error',
        '--max-time',
        '15',
        'https://raw.githubusercontent.com/KDE/kitinerary/$revision/autotests/structureddata/${entry.key}.html',
      ], stdoutEncoding: utf8);
      expect(response.exitCode, 0, reason: response.stderr);
      final drafts = emlDrafts(
        utf8.encode(
          'Subject: Public example\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n${response.stdout}',
        ),
      );
      expect(
        drafts.map(
          (d) => ['名称', '出发地', '目的地'].map((k) => d.fields[k]).join(' '),
        ),
        entry.value,
      );
      for (final d in drafts) {
        expect(d.fields['来源'], contains('Public example'));
        expect(d.kind, LegKind.flight);
        expect(d.fields['订单号'], isNotEmpty);
        if (entry.key.startsWith('os-') || entry.key.startsWith('google-')) {
          expect(d.warning, isNull);
          final leg = Leg(d.kind, d.state, d.fields);
          expect(leg.end.isAfter(leg.start), isTrue);
          if (entry.key.startsWith('google-')) {
            expect(
              leg.end.difference(leg.start),
              const Duration(hours: 7, minutes: 15),
            );
          }
        } else {
          expect(d.warning, isNotNull);
        }
      }
    });
  }
}
