import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'response_bytes.dart';

// Names from the Hong Kong City Dashboard journey-time-info dataset.
const trafficRoutes = {
  ('H1', 'CH'): '告士打道东行近税务大楼 → 红磡海底隧道',
  ('H11', 'CH'): '东区走廊西行近鲤景湾 → 红磡海底隧道',
  ('K04', 'CH'): '公主道南行近爱民邨 → 红磡海底隧道',
  ('SJ1', 'LRT'): '大埔公路近沙田马场 → 狮子山隧道',
};

class RoadTime {
  RoadTime(this.route, this.minutes, this.captured);
  final String route;
  final int minutes;
  final DateTime captured;
  bool fresh(DateTime now) =>
      !captured.isAfter(now) &&
      now.difference(captured) < const Duration(minutes: 10);
  String get hongKongTime => captured
      .add(const Duration(hours: 8))
      .toIso8601String()
      .substring(0, 16)
      .replaceFirst('T', ' ');
}

List<RoadTime> parseTraffic(String input, DateTime now) {
  final root = XmlDocument.parse(input).rootElement;
  if (root.name.local != 'jtis_journey_list') {
    throw const FormatException('路况格式异常');
  }
  final times = <String, RoadTime>{};
  final seen = <String>{};
  for (final row in root.findElements('jtis_journey_time')) {
    String field(String key) =>
        row.findElements(key).singleOrNull?.innerText.trim() ?? '';
    final name = trafficRoutes[(field('LOCATION_ID'), field('DESTINATION_ID'))];
    if (name == null) continue;
    if (!seen.add(name)) {
      times.remove(name);
      continue;
    }
    if (field('JOURNEY_TYPE') != '1' || field('JOURNEY_DESC').isNotEmpty) {
      continue;
    }
    final minutes = int.tryParse(field('JOURNEY_DATA'), radix: 10);
    final stamp = field('CAPTURE_DATE');
    final local = DateTime.tryParse('${stamp}Z');
    if (minutes == null ||
        minutes < 1 ||
        minutes > 360 ||
        local == null ||
        local.toIso8601String() != '$stamp.000Z') {
      continue;
    }
    final time = RoadTime(
      name,
      minutes,
      local.subtract(const Duration(hours: 8)),
    );
    if (time.fresh(now)) times[name] = time;
  }
  if (times.isEmpty) throw const FormatException('暂无有效路况');
  return times.values.toList();
}

Future<List<RoadTime>> fetchTraffic(http.Client client) async {
  final uri = Uri.https(
    'resource.data.one.gov.hk',
    '/td/jss/Journeytimev2.xml',
  );
  final response = await client
      .send(http.Request('GET', uri)..followRedirects = false)
      .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    await response.stream
        .listen(null)
        .cancel()
        .timeout(const Duration(seconds: 2));
    throw const FormatException('路况服务暂不可用');
  }
  return parseTraffic(
    utf8.decode(await responseBytes(response.stream, 512 * 1024)),
    DateTime.now(),
  );
}
