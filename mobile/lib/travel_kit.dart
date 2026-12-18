import 'actions.dart';
import 'agenda.dart';
import 'border_guide.dart';
import 'itinerary.dart';
import 'knowledge.dart';
import 'travel_weather.dart';

class TravelKit {
  TravelKit(this.id, this.revision, this.start, this.end);
  final String id;
  int revision;
  DateTime start, end;
  City? city;
  DateTime? fetched;
  List<WeatherDay> weather = [];
  String notes = '';
  final checked = <String>{};
  final guides = <String, BorderGuide>{};

  factory TravelKit.forOrder(Reservation order) {
    final leg = order.current;
    final arrival = DateTime.parse(leg['结束'].substring(0, 10));
    final stay = leg.kind == LegKind.hotel || leg.kind == LegKind.rental;
    final from = stay ? DateTime.parse(leg['开始'].substring(0, 10)) : arrival;
    return TravelKit(
      order.record.id,
      order.history.length,
      from,
      arrival.isBefore(from) ? from : arrival,
    );
  }
  factory TravelKit.decode(Reservation row) {
    final data = row.kit;
    if (data == null) return TravelKit.forOrder(row);
    final kit = TravelKit(
      row.record.id,
      data['revision'],
      DateTime.parse(data['start']),
      DateTime.parse(data['end']),
    );
    kit.checked.addAll(List<String>.from(data['checked']));
    kit.notes = data['notes'];
    for (final item in data['guides'] ?? const []) {
      final guide = BorderGuide.decode(item);
      kit.guides[guide.url] = guide;
    }
    if (data['city'] != null) kit.city = City.from(data['city']);
    if (data['fetched'] != null) kit.fetched = DateTime.parse(data['fetched']);
    kit.weather = [for (final entry in data['weather']) WeatherDay.from(entry)];
    return kit;
  }
  Memory save(Reservation order) {
    if (id != order.record.id || revision != order.history.length) {
      throw const FormatException('订单已变更，请复核日期与城市');
    }
    if (end.isBefore(start) || notes.length > 5000) {
      throw const FormatException('请核对日期与备注');
    }
    return order.record.change(
      body: Reservation.encode(order.history, {
        'revision': revision,
        'start': isoDay(start),
        'end': isoDay(end),
        'checked': checked.toList(),
        'notes': notes,
        'guides': guides.values.toList(),
        'city': city,
        'fetched': fetched?.toIso8601String(),
        'weather': weather,
      }),
    );
  }

  void select(City next) {
    if (city?.lat != next.lat ||
        city?.lon != next.lon ||
        city?.code != next.code) {
      checked.clear();
      weather = [];
      fetched = null;
    }
    city = next;
  }

  List<WeatherDay> get days => weather
      .where(
        (w) =>
            w.date.compareTo(isoDay(start)) >= 0 &&
            w.date.compareTo(isoDay(end)) <= 0,
      )
      .toList();
  int get totalDays =>
      DateTime.utc(
        end.year,
        end.month,
        end.day,
      ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
      1;
  List<String> get packing => [
    '核对护照有效期及空白页',
    '核对目的地签证与入境申报',
    '核对转机地过境许可与行李直挂',
    '往返行程、住宿凭证和保险',
    '开通漫游或准备当地 SIM 卡',
    '银行卡境外支付和备用现金',
    '充电器与${plug[city?.code] ?? "当地插座转换头"}',
    ...clothing(days),
    '常用药及入境携药证明',
    '下载离线地图和翻译包',
  ];
  void setStart(DateTime d) {
    start = day(d);
    if (end.isBefore(start)) end = start;
  }
}

const plug = {
  'JP': 'A 型插头（100V）',
  'US': 'A/B 型插头（120V）',
  'GB': 'G 型插头（230V）',
  'SG': 'G 型插头（230V）',
  'AU': 'I 型插头（230V）',
  'FR': 'E 型插头（230V）',
  'DE': 'F 型插头（230V）',
};
