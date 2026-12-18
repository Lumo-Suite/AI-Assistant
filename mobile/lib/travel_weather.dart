import 'dart:convert';

import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

class City {
  const City(
    this.name,
    this.country,
    this.code,
    this.region,
    this.zone,
    this.lat,
    this.lon,
  );
  final String name, country, code, region, zone;
  final double lat, lon;
  String get label => [
    name,
    if (region.isNotEmpty && region != name) region,
    country,
  ].join(' · ');
  factory City.from(Json data) {
    final latitude = (data['latitude'] as num).toDouble();
    final longitude = (data['longitude'] as num).toDouble();
    if (latitude.abs() > 90 || longitude.abs() > 180) {
      throw const FormatException('城市坐标无效');
    }
    return City(
      data['name'],
      data['country'] ?? '',
      data['country_code'] ?? '',
      data['admin1'] ?? '',
      data['timezone'],
      latitude,
      longitude,
    );
  }
  Json toJson() => {
    'name': name,
    'country': country,
    'country_code': code,
    'admin1': region,
    'timezone': zone,
    'latitude': lat,
    'longitude': lon,
  };
}

Future<Json> _read(http.Client client, Uri uri) async {
  final response = await client.get(uri).timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw const FormatException('天气服务暂不可用');
  return jsonDecode(utf8.decode(response.bodyBytes));
}

Future<List<City>> findCities(http.Client client, String text) async {
  const common = {
    '东京': 'Tokyo',
    '大阪': 'Osaka',
    '京都': 'Kyoto',
    '首尔': 'Seoul',
    '曼谷': 'Bangkok',
    '新加坡': 'Singapore',
    '巴黎': 'Paris',
    '悉尼': 'Sydney',
    '伦敦': 'London',
    '纽约': 'New York',
  };
  final query = text.trim();
  if (query.length < 2 || query.length > 80) {
    throw const FormatException('请核对城市名称');
  }
  final data = await _read(
    client,
    Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': common[query] ?? query,
      'count': '5',
      'language': 'zh',
      'format': 'json',
    }),
  );
  return [
    for (final place in data['results'] ?? const [])
      if (place['timezone'] != null) City.from(place),
  ];
}

class WeatherDay {
  WeatherDay(this.date, this.low, this.high, this.rain) {
    final parsed = DateTime.tryParse(date);
    if (parsed == null ||
        parsed.toIso8601String().substring(0, 10) != date ||
        low > high ||
        low < -100 ||
        high > 70 ||
        rain != null && (rain! < 0 || rain! > 100)) {
      throw const FormatException('预报数据无效');
    }
  }
  final String date;
  final num low, high;
  final int? rain;
  Json toJson() => {'day': date, 'low': low, 'high': high, 'rain': rain};
  factory WeatherDay.from(Json data) =>
      WeatherDay(data['day'], data['low'], data['high'], data['rain']);
}

Future<List<WeatherDay>> getForecast(http.Client client, City city) async {
  const high = 'temperature_2m_max',
      low = 'temperature_2m_min',
      rain = 'precipitation_probability_max';
  final data = await _read(
    client,
    Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': city.lat.toString(),
      'longitude': city.lon.toString(),
      'daily': '$high,$low,$rain',
      'timezone': city.zone,
      'forecast_days': '16',
    }),
  );
  final daily = data['daily'];
  final units = data['daily_units'];
  if (units[low] != '°C' || units[high] != '°C' || units[rain] != '%') {
    throw const FormatException('天气单位无法识别');
  }
  final List dates = daily['time'];
  final result = [
    for (final (i, date) in dates.indexed)
      if (daily[low][i] != null && daily[high][i] != null)
        WeatherDay(date, daily[low][i], daily[high][i], daily[rain][i]),
  ];
  if (result.isEmpty) throw const FormatException('暂无有效预报');
  return result;
}

List<String> clothing(Iterable<WeatherDay> days) => [
  if (days.any((d) => d.low <= 5))
    '保暖外套、围巾和手套'
  else if (days.any((d) => d.low < 16))
    '薄外套和长裤',
  if (days.any((d) => d.high >= 28)) '透气短袖、防晒帽和防晒用品',
  if (days.any((d) => d.high - d.low >= 10)) '早晚温差大，准备分层衣物',
  if (days.any((d) => (d.rain ?? 0) >= 40)) '雨伞或防水外套',
];
