import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'itinerary.dart';
import 'response_bytes.dart';

enum RentalCity {
  paris('巴黎', 'Europe/Paris', 'EUR'),
  lyon('里昂', 'Europe/Paris', 'EUR'),
  berlin('柏林', 'Europe/Berlin', 'EUR'),
  madrid('马德里', 'Europe/Madrid', 'EUR'),
  barcelona('巴塞罗那', 'Europe/Madrid', 'EUR'),
  oslo('奥斯陆', 'Europe/Oslo', 'NOK');

  const RentalCity(this.label, this.zone, this.currency);
  final String label, zone, currency;
}

class RentalCar {
  const RentalCar(
    this.model,
    this.web,
    this.seats,
    this.automatic,
    this.hourly,
    this.daily,
    this.city,
  );
  final String model;
  final Uri web;
  final int seats;
  final bool? automatic;
  final num? hourly;
  final num daily;
  final RentalCity city;
  String get label => [
    '$seats 座',
    if (automatic != null) automatic! ? '自动挡' : '手动挡',
    '原地还车',
  ].join(' · ');
  String get average => [
    '${city.currency} $daily / 日',
    if (hourly != null) '${city.currency} $hourly / 小时',
  ].join(' · ');

  OrderDraft draft() => OrderDraft(LegKind.rental, LegState.booked, {
    '名称': 'Getaround · $model',
    '开始时区': city.zone,
    '结束时区': city.zone,
    '来源': web.toString(),
    '日程': '显示',
  }, warning: '仅在取得正式确认单后登记。请核对车牌、取还车地点和时间、费用与退改规则。');
}

class RentalInventory {
  const RentalInventory(this.city, this.stamp, this.expires, this.cars);
  final RentalCity city;
  final DateTime stamp, expires;
  final List<RentalCar> cars;
  bool current(DateTime now) =>
      !now.isBefore(stamp.subtract(const Duration(minutes: 1))) &&
      now.isBefore(expires);
  List<RentalCar> filter({
    int seats = 1,
    bool automatic = false,
    num? budget,
    String keyword = '',
  }) => cars
      .where(
        (car) =>
            car.seats >= seats &&
            (!automatic || car.automatic == true) &&
            (budget == null || car.daily <= budget) &&
            car.model.toLowerCase().contains(keyword.trim().toLowerCase()),
      )
      .toList();
}

typedef _Json = Map<String, dynamic>;

Map<String, _Json> _unique(List records, String field) {
  final seen = <String>{};
  final out = <String, _Json>{};
  for (final row in records.whereType<_Json>()) {
    final key = row[field];
    if (key is! String || key.isEmpty) continue;
    if (!seen.add(key)) {
      out.remove(key);
    } else {
      out[key] = row;
    }
  }
  return out;
}

RentalCar? _car(RentalCity city, _Json status, _Json? type, _Json? plan) {
  if (status['is_reserved'] != false ||
      status['is_disabled'] != false ||
      type == null ||
      type['form_factor'] != 'car' ||
      type['return_constraint'] != 'roundtrip_station' ||
      plan == null ||
      plan['currency'] != city.currency ||
      plan['price'] != 0) {
    return null;
  }
  final urls = status['rental_uris'];
  final raw = urls is _Json ? urls['web'] : null;
  if (raw is! String ||
      raw.length > 512 ||
      !RegExp(r'^https://getaround\.com/car-rental/[a-z0-9-]+/[a-z0-9-]+-\d+$')
          .hasMatch(raw)) {
    return null;
  }
  final names = type['name'];
  final seats = type['rider_capacity'];
  final rates = plan['per_min_pricing'];
  if (names is! List ||
      seats is! int ||
      seats < 1 ||
      seats > 20 ||
      rates is! List) {
    return null;
  }
  final model = names
      .whereType<_Json>()
      .where((entry) => entry['language'] == 'en')
      .singleOrNull?['text'];
  if (model is! String ||
      model.trim().isEmpty ||
      model.length > 128 ||
      RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(model)) {
    return null;
  }
  num? rate(int interval) {
    final r = rates
        .whereType<_Json>()
        .where((e) => e['interval'] == interval)
        .singleOrNull?['rate'];
    return r is num && r.isFinite && r > 0 && r <= 1000000 ? r : null;
  }

  final daily = rate(1440);
  if (daily == null) return null;
  final equipment = type['vehicle_accessories'];
  final auto = equipment is List && equipment.contains('automatic');
  final manual = equipment is List && equipment.contains('manual');
  return RentalCar(
    model.trim(),
    Uri.parse(raw),
    seats,
    auto == manual ? null : auto,
    rate(60),
    daily,
    city,
  );
}

RentalInventory parseRentals(
  ({RentalCity city, List<Uint8List> bytes, DateTime now}) input,
) {
  final feeds = <String, List>{};
  DateTime? oldest, latest, expires;
  for (final (i, name) in ['vehicles', 'vehicle_types', 'plans'].indexed) {
    final feed = jsonDecode(utf8.decode(input.bytes[i])) as _Json;
    final time = feed['last_updated'];
    final ttl = feed['ttl'];
    final stamp = time is String ? DateTime.tryParse(time) : null;
    if (feed['version'] != '3.0' ||
        stamp == null ||
        !stamp.isUtc ||
        ttl is! int ||
        ttl <= 0 ||
        stamp.isAfter(input.now.add(const Duration(minutes: 1)))) {
      throw const FormatException('车辆数据版本或时间异常');
    }
    final limit = stamp.add(Duration(seconds: ttl.clamp(1, 300)));
    if (!input.now.isBefore(limit)) {
      throw const FormatException('车辆数据已过期，请稍后刷新');
    }
    if (oldest == null || stamp.isBefore(oldest)) oldest = stamp;
    if (latest == null || stamp.isAfter(latest)) latest = stamp;
    if (expires == null || limit.isBefore(expires)) expires = limit;
    feeds[name] = feed['data'][name] as List;
  }
  if (latest!.difference(oldest!) > const Duration(minutes: 1)) {
    throw const FormatException('车辆与价格更新时间不一致，请刷新');
  }
  final types = _unique(feeds['vehicle_types']!, 'vehicle_type_id');
  final plans = _unique(feeds['plans']!, 'plan_id');
  final rows = _unique(feeds['vehicles']!, 'vehicle_id');
  final seen = <Uri>{};
  final cars = <RentalCar>[];
  for (final status in rows.values) {
    final car = _car(
      input.city,
      status,
      types[status['vehicle_type_id']],
      plans[status['pricing_plan_id']],
    );
    if (car != null && seen.add(car.web)) cars.add(car);
  }
  cars.sort((a, b) => a.daily.compareTo(b.daily));
  return RentalInventory(input.city, oldest, expires!, cars);
}

Future<RentalInventory> fetchRentals(
  http.Client client,
  RentalCity city, {
  DateTime Function()? clock,
}) async {
  final bytes = <Uint8List>[];
  for (final endpoint in [
    'vehicle_status',
    'vehicle_types',
    'system_pricing_plans',
  ]) {
    final uri = Uri.https('getaround.com', '/gbfs/v3/${city.name}/$endpoint');
    final response = await client
        .send(http.Request('GET', uri)..followRedirects = false)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      await response.stream
          .listen(null)
          .cancel()
          .timeout(const Duration(seconds: 2));
      throw const FormatException('租车服务暂不可用，请稍后重试');
    }
    bytes.add(await responseBytes(response.stream, 4 * 1024 * 1024));
  }
  return compute(parseRentals, (
    city: city,
    bytes: bytes,
    now: (clock ?? DateTime.now)(),
  ));
}
