import 'dart:convert';

import 'package:http/http.dart' as http;

String _date(DateTime d) => d.toIso8601String().substring(0, 10);
String euros(int cents) =>
    '€${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

int fareCents(String input) {
  final text = input.trim();
  if (!RegExp(r'^\d{1,6}(\.\d{1,2})?$').hasMatch(text)) {
    throw const FormatException('请输入有效欧元金额，最多两位小数');
  }
  final parts = text.split('.');
  final cents =
      int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  if (cents <= 0) throw const FormatException('金额须大于零');
  return cents;
}

class FareQuote {
  const FareQuote(
    this.cents,
    this.number,
    this.departure,
    this.arrival,
    this.published,
  );
  final int cents;
  final String number, departure, arrival;
  final int? published;
  String get label => '${euros(cents)} · $number';
  String get times =>
      '${departure.substring(11, 16)} 至 ${arrival.substring(11, 16)}${arrival.substring(0, 10) == departure.substring(0, 10) ? "" : "（${arrival.substring(0, 10)}）"}';
  String get key => '$number:$departure:$arrival:$cents';
  Map<String, dynamic> toJson() => {
    'cents': cents,
    'number': number,
    'departure': departure,
    'arrival': arrival,
    'published': published,
  };
  factory FareQuote.from(Map data) => FareQuote(
    data['cents'],
    data['number'],
    data['departure'],
    data['arrival'],
    data['published'],
  );
}

class FareRoute {
  FareRoute(String origin, String destination, this.date, this.target)
    : from = origin.trim().toUpperCase(),
      to = destination.trim().toUpperCase() {
    final pattern = RegExp(r'^[A-Z]{3}$');
    final d = DateTime.tryParse(date);
    if (!pattern.hasMatch(from) || !pattern.hasMatch(to) || from == to) {
      throw const FormatException('请填写不同的三字机场代码');
    }
    if (d == null || _date(d) != date) throw const FormatException('出发日期无效');
    if (target != null && (target! <= 0 || target! > 99999999)) {
      throw const FormatException('目标价格无效');
    }
  }
  final String from, to, date;
  final int? target;
  String get label => '$from → $to · $date';
  bool expired(DateTime now) => date.compareTo(_date(now.toLocal())) < 0;
  bool reached(int cents) => target != null && cents <= target!;
  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'date': date,
    'target': target,
  };
  factory FareRoute.from(Map m) =>
      FareRoute(m['from'], m['to'], m['date'], m['target']);

  Uri get url => Uri.https('www.ryanair.com', '/api/farfnd/v4/oneWayFares', {
    'departureAirportIataCode': from,
    'arrivalAirportIataCode': to,
    'outboundDepartureDateFrom': date,
    'outboundDepartureDateTo': date,
    'market': 'en-ie',
    'currency': 'EUR',
  });
  Uri get search => Uri.https('www.ryanair.com', '/ie/en/trip/flights/select', {
    'adults': '1',
    'teens': '0',
    'children': '0',
    'infants': '0',
    'dateOut': date,
    'isConnectedFlight': 'false',
    'isReturn': 'false',
    'originIata': from,
    'destinationIata': to,
  });
  Future<FareQuote?> read(http.Client client) async {
    final res = await client.send(
      http.Request('GET', url)..followRedirects = false,
    );
    if (res.statusCode != 200) {
      await res.stream.listen(null).cancel();
      throw FormatException(
        res.statusCode == 429 ? '航司查询频繁，请稍后重试' : '航司查询失败（${res.statusCode}）',
      );
    }
    final bytes = <int>[];
    await for (final chunk in res.stream) {
      if (bytes.length + chunk.length > 512000) {
        throw const FormatException('航司响应过大');
      }
      bytes.addAll(chunk);
    }
    const invalid = FormatException('航司报价格式或行程不匹配');
    try {
      final data = jsonDecode(utf8.decode(bytes));
      final fares = data['fares'] as List;
      if (data['nextPage'] != null || data['size'] != fares.length) {
        throw invalid;
      }
      FareQuote? best;
      for (final f in fares) {
        final out = f['outbound'];
        final price = out['price'];
        final departure = out['departureDate'] as String,
            arrival = out['arrivalDate'] as String;
        final flight = out['flightNumber'] as String;
        bool valid(String s) =>
            RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$').hasMatch(s) &&
            DateTime.parse('${s}Z').toIso8601String().startsWith(s);
        if (out['departureAirport']['iataCode'] != from ||
            out['arrivalAirport']['iataCode'] != to ||
            !valid(departure) ||
            !valid(arrival) ||
            !departure.startsWith('${date}T') ||
            !RegExp(r'^[A-Z0-9]{2}\s?\d{1,4}[A-Z]?$').hasMatch(flight) ||
            price['currencyCode'] != 'EUR' ||
            price['value'] is! num) {
          throw invalid;
        }
        final cents = fareCents(price['value'].toString());
        final quote = FareQuote(
          cents,
          flight,
          departure,
          arrival,
          out['priceUpdated'],
        );
        if (best == null || cents < best.cents) best = quote;
      }
      return best;
    } catch (_) {
      throw invalid;
    }
  }
}
