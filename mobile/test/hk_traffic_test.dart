import 'package:ai_assistant/hk_traffic.dart';
import 'package:ai_assistant/morning_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String row({
  String stamp = '2026-12-18T00:02:00',
  String dest = 'CH',
  String minutes = '7',
  String type = '1',
}) =>
    '<jtis_journey_time><LOCATION_ID>H1</LOCATION_ID><DESTINATION_ID>$dest</DESTINATION_ID>'
    '<CAPTURE_DATE>$stamp</CAPTURE_DATE><JOURNEY_TYPE>$type</JOURNEY_TYPE>'
    '<JOURNEY_DATA>$minutes</JOURNEY_DATA><JOURNEY_DESC/></jtis_journey_time>';
String feed(String rows) =>
    '<jtis_journey_list xmlns="http://data.one.gov.hk/td">$rows</jtis_journey_list>';
void main() {
  test(
    'match both road endpoints and convert Hong Kong time across midnight',
    () {
      final now = DateTime.utc(2026, 12, 17, 16, 5);
      final result = parseTraffic(
        feed(row() + row(dest: 'EH', minutes: '10')),
        now,
      ).single;
      expect(result.minutes, 7);
      expect(result.captured, DateTime.utc(2026, 12, 17, 16, 2));
      expect(result.hongKongTime, '2026-12-18 00:02');
      expect(result.fresh(DateTime.utc(2026, 12, 17, 16, 12)), isFalse);
      for (final invalid in [
        row(stamp: '2026-12-17T23:55:00'),
        row(stamp: '2026-12-18T00:06:00'),
        row(stamp: '2026-12-17T24:02:00'),
        row(minutes: '0'),
        row(type: '2'),
        row() + row(minutes: '8'),
        row(dest: 'EH'),
      ]) {
        expect(() => parseTraffic(feed(invalid), now), throwsFormatException);
      }
    },
  );
  testWidgets('traffic is opt in and retry sends no destination', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var requests = 0;
    final client = MockClient.streaming((req, _) async {
      requests++;
      expect(
        req.url.toString(),
        'https://resource.data.one.gov.hk/td/jss/Journeytimev2.xml',
      );
      expect(req.followRedirects, isFalse);
      if (requests == 1) {
        return http.StreamedResponse(const Stream.empty(), 503);
      }
      final stamp = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 8))
          .toIso8601String()
          .substring(0, 19);
      final bytes = feed(row(stamp: stamp)).codeUnits;
      return http.StreamedResponse(
        Stream.fromIterable([bytes.take(42).toList(), bytes.sublist(42)]),
        200,
      );
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TrafficPanel(client: client)),
      ),
    );
    expect(requests, 0);
    for (var i = 1; i <= 2; i++) {
      await t.tap(find.text('查看香港路况'));
      await t.pump(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3));
      expect(
        find.byType(LinearProgressIndicator),
        findsNothing,
        reason: 'attempt $i count $requests',
      );
      await t.pumpAndSettle();
      expect(requests, i);
      expect(find.text('路况更新失败或已过期'), i == 1 ? findsOneWidget : findsNothing);
    }
    expect(find.textContaining('约 7 分钟'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
