import 'dart:convert';

import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

import 'actions.dart';
import 'knowledge.dart';

enum LegKind {
  flight('航班'),
  rail('火车'),
  hotel('酒店'),
  transfer('接送'),
  rental('租车');

  const LegKind(this.label);
  final String label;
}

enum LegState {
  booked('已确认'),
  changed('已变更'),
  cancelled('已取消');

  const LegState(this.label);
  final String label;
}

final _zoneNames = (() {
  zones.initializeTimeZones();
  return tz.timeZoneDatabase.locations.keys.toSet();
})();
void ensureTravelZones() {
  if (_zoneNames.isEmpty) throw const FormatException('时区数据不可用');
}

String localStamp(DateTime d) =>
    '${isoDay(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
Duration? fixedOffset(String zone) {
  if (zone == 'UTC') return Duration.zero;
  final m = RegExp(r'^UTC([+-])(\d{2}):([0-5]\d)$').firstMatch(zone);
  if (m == null) return null;
  final minutes = int.parse(m[2]!) * 60 + int.parse(m[3]!);
  if (minutes > 14 * 60) throw const FormatException('时差超出范围');
  return Duration(minutes: m[1] == '-' ? -minutes : minutes);
}

DateTime instant(String value, String zone) {
  final offset = fixedOffset(zone);
  if (offset == null && !_zoneNames.contains(zone)) {
    throw const FormatException('请核对时区，例如 Asia/Tokyo');
  }
  final d = DateTime.tryParse('${value.trim()}Z');
  if (d == null || localStamp(d) != value.trim()) {
    throw const FormatException('日期时间应为 YYYY-MM-DD HH:mm');
  }
  if (offset != null) return d.subtract(offset);
  final loc = tz.getLocation(zone);
  final candidates = <DateTime>{};
  for (final offset in loc.zones.map((z) => z.offset).toSet()) {
    final t = d.subtract(offset);
    if (localStamp(tz.TZDateTime.from(t, loc)) == value.trim()) {
      candidates.add(t);
    }
  }
  if (candidates.length != 1) {
    throw const FormatException('夏令时切换导致本地时间不存在或重复，请换算为 UTC 录入');
  }
  return candidates.single;
}

class Leg {
  Leg(this.kind, this.state, Map<String, String> input)
    : fields = Map.unmodifiable(
        input.map((key, v) => MapEntry(key, v.trim())),
      ) {
    for (final key in ['订单号', '名称', '出发地', '开始', '结束', '开始时区', '结束时区', '来源']) {
      if (this[key].isEmpty) throw FormatException('请补充$key');
    }
    if (kind != LegKind.hotel && this['目的地'].isEmpty) {
      throw const FormatException('请补充目的地');
    }
    if (!end.isAfter(start)) throw const FormatException('结束须晚于开始，请核对时差');
    if (deadline?.isAfter(start) == true) {
      throw const FormatException('免费取消期限晚于开始时间');
    }
  }
  final LegKind kind;
  final LegState state;
  final Map<String, String> fields;
  String operator [](String key) => fields[key] ?? '';
  int get leaveMinutes =>
      this['日程'] == '显示' && (kind == LegKind.flight || kind == LegKind.rail)
      ? int.tryParse(this['提前出门']) ?? 0
      : 0;
  DateTime? get leaveAt => leaveMinutes <= 0
      ? null
      : start.subtract(Duration(minutes: leaveMinutes));
  late final DateTime start = instant(this['开始'], this['开始时区']);
  late final DateTime end = instant(this['结束'], this['结束时区']);
  late final DateTime? deadline = this['免费取消'].isEmpty
      ? null
      : instant(this['免费取消'], this['开始时区']);
  String get route =>
      [this['出发地'], if (this['目的地'].isNotEmpty) this['目的地']].join(' → ');
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'state': state.name,
    'fields': fields,
  };
  factory Leg.fromJson(Map<String, dynamic> j) => Leg(
    LegKind.values.byName(j['kind']),
    LegState.values.byName(j['state']),
    Map<String, String>.from(j['fields']),
  );
}

class Reservation {
  Reservation(this.record, this.history, [this.kit]);
  final Map<String, dynamic>? kit;
  final Memory record;
  final List<Leg> history;
  Leg get current => history.last;
  factory Reservation.decode(Memory record) {
    final List data = jsonDecode(record.body);
    return Reservation(record, [
      for (final item in data) Leg.fromJson(item),
    ], data.last['kit']);
  }
  static String encode(List<Leg> history, Map<String, dynamic>? kit) {
    final data = [for (final item in history) item.toJson()];
    if (kit != null) data.last['kit'] = kit;
    return jsonEncode(data);
  }

  static Memory revise(
    Leg next, {
    Reservation? prior,
    Iterable<Reservation> others = const [],
  }) {
    if (prior != null) {
      if (prior.current['订单号'] != next['订单号'] ||
          prior.current.kind != next.kind) {
        throw const FormatException('不能变更订单编号或类型');
      }
      final current = prior.current;
      if (current.state == next.state &&
          {
            ...current.fields.keys,
            ...next.fields.keys,
          }.every((k) => current[k] == next[k])) {
        throw const FormatException('订单无变化');
      }
    }
    for (final row in others) {
      final r = row.current;
      if (prior?.record.id != row.record.id &&
          r.kind == next.kind &&
          r['订单号'] == next['订单号'] &&
          r.start == next.start &&
          r['出发地'] == next['出发地']) {
        throw const FormatException('同一订单已存在该行程，请修改原记录');
      }
    }
    final history = [...?prior?.history, next];
    return Memory(
      id: prior?.record.id,
      created: prior?.record.created,
      subject: Subject.travel,
      title: next['名称'],
      date: DateTime.parse(next['开始'].substring(0, 10)),
      body: encode(history, prior?.kit),
      source: next['来源'],
      allowed: false,
    );
  }
}

// Project from the current revision, so cancelled legs leave no orphan tasks.
class TravelEvent {
  const TravelEvent(
    this.order,
    this.action,
    this.utc,
    this.localTime,
    this.zone,
  );
  final Reservation order;
  final String action, localTime, zone;
  final DateTime utc;
  DateTime get date {
    final local = utc.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  String get title => '$action · ${order.current['名称']}';
  String get details => [
    '$localTime · $zone',
    if (localStamp(utc.toLocal()) != localTime)
      '本机时间 · ${localStamp(utc.toLocal())}',
    if (action == '出发' && order.current['出发航站楼'].isNotEmpty)
      '航站楼 · ${order.current['出发航站楼']}',
    if (action == '出发' && order.current['登机口'].isNotEmpty)
      '登机口 · ${order.current['登机口']}',
  ].join('\n');
}

List<TravelEvent> travelEvents(Iterable<Reservation> orders) {
  final events = <TravelEvent>[];
  for (final order in orders) {
    final leg = order.current;
    if (leg.state == LegState.cancelled || leg['日程'] != '显示') continue;
    final (start, end) = switch (leg.kind) {
      LegKind.hotel => ('入住', '退房'),
      LegKind.rental => ('取车', '还车'),
      _ => ('出发', '到达'),
    };
    if (leg.leaveAt case final DateTime leave) {
      final zone = leg['开始时区'];
      final offset = fixedOffset(zone);
      final departure = offset != null
          ? leave.add(offset)
          : tz.TZDateTime.from(leave, tz.getLocation(zone));
      events.add(TravelEvent(order, '出门', leave, localStamp(departure), zone));
    }
    events.add(TravelEvent(order, start, leg.start, leg['开始'], leg['开始时区']));
    events.add(TravelEvent(order, end, leg.end, leg['结束'], leg['结束时区']));
    if (leg.deadline != null) {
      events.add(
        TravelEvent(order, '免费取消截止', leg.deadline!, leg['免费取消'], leg['开始时区']),
      );
    }
  }
  return events..sort((a, b) => a.utc.compareTo(b.utc));
}

String _icalTime(DateTime t) =>
    '${t.toUtc().toIso8601String().substring(0, 19).replaceAll(RegExp('[-:]'), '')}Z';
String _escape(String s) => s
    .replaceAll('\\', '\\\\')
    .replaceAll(RegExp(r'[\r\n]+'), r'\n')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,');
String _fold(String s) {
  final out = StringBuffer();
  var count = 0;
  for (final c in s.runes) {
    final len = c < 128
        ? 1
        : c < 2048
        ? 2
        : c < 65536
        ? 3
        : 4;
    if (count + len > 75) {
      out.write('\r\n ');
      count = 1;
    }
    out.writeCharCode(c);
    count += len;
  }
  return out.toString();
}

String itineraryCalendar(Iterable<Reservation> items) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Lumo Suite//AI Assistant//ZH',
  ];
  for (final row in items) {
    final leg = row.current;
    lines.addAll([
      'BEGIN:VEVENT',
      'UID:${_escape(row.record.id)}@ai-assistant.local',
      'SEQUENCE:${row.history.length - 1}',
      'DTSTAMP:${_icalTime(row.record.updated)}',
      'STATUS:${leg.state == LegState.cancelled ? 'CANCELLED' : 'CONFIRMED'}',
      'SUMMARY:${_escape(leg['名称'])}',
      'LOCATION:${_escape(leg.route)}',
      'DTSTART:${_icalTime(leg.start)}',
      'DTEND:${_icalTime(leg.end)}',
      if (leg.leaveAt != null && leg.state != LegState.cancelled) ...[
        'BEGIN:VALARM',
        'ACTION:DISPLAY',
        'DESCRIPTION:出门提醒',
        'TRIGGER:-PT${leg.leaveMinutes}M',
        'END:VALARM',
      ],
      if (leg.deadline != null && leg.state != LegState.cancelled) ...[
        'BEGIN:VALARM',
        'ACTION:DISPLAY',
        'DESCRIPTION:免费取消即将截止',
        'TRIGGER;VALUE=DATE-TIME:${_icalTime(leg.deadline!.subtract(const Duration(hours: 1)))}',
        'END:VALARM',
      ],
      'END:VEVENT',
    ]);
  }
  return [...lines.map(_fold), 'END:VCALENDAR', ''].join('\r\n');
}

class OrderDraft {
  OrderDraft(this.kind, this.state, this.fields, {this.warning});
  final String? warning;
  final LegKind kind;
  final LegState state;
  final Map<String, String> fields;
  static List<OrderDraft> parseAll(String text, String source) {
    final headings = RegExp(
      r'^[ \t]*(?:第?\d+段(?:行程|航程)?|航段[ \t]*\d+|(?:segment|leg)[ \t]+\d+)[ \t]*[:：]?[ \t]*\r?$',
      multiLine: true,
      caseSensitive: false,
    ).allMatches(text).toList();
    if (headings.length < 2) return [OrderDraft.parse(text, source)];
    final header = text.substring(0, headings.first.start);
    final drafts = <OrderDraft>[];
    for (final (i, heading) in headings.indexed) {
      final end = i + 1 < headings.length ? headings[i + 1].start : text.length;
      final part = text.substring(heading.end, end);
      drafts.add(OrderDraft.parse('$part\n$header', source));
    }
    return drafts;
  }

  factory OrderDraft.parse(String text, String source) {
    String read(String names) =>
        RegExp(
          '(?:^|\\n)[ \\t]*(?:$names)[ \\t]*[:：][ \\t]*([^\\r\\n]+)',
          caseSensitive: false,
        ).firstMatch(text)?.group(1)?.trim() ??
        '';
    final flight = read('航班号?|flight(?: number)?');
    final train = read('车次|train(?: number)?');
    final room = read('酒店名称|酒店|hotel(?: name)?');
    final kind = switch ((flight, train, room)) {
      (String f, _, _) when f.isNotEmpty => LegKind.flight,
      (_, String t, _) when t.isNotEmpty => LegKind.rail,
      (_, _, String h) when h.isNotEmpty => LegKind.hotel,
      _
          when RegExp(
            r'入住|退房|酒店|hotel|check.out',
            caseSensitive: false,
          ).hasMatch(text) =>
        LegKind.hotel,
      _ when RegExp('火车|高铁|train', caseSensitive: false).hasMatch(text) =>
        LegKind.rail,
      _ => LegKind.flight,
    };
    final skip = RegExp(
      r'退改|政策|条款|规则|如需|如果|不得|不可|可改签|手续费|改签费|未取消|\b(if|may|can|cannot|not|unless|policy|policies|fee|terms)\b',
      caseSensitive: false,
    );
    final status = read('订单状态|预订状态|状态|(?:booking |reservation )?status');
    final lines = status.isEmpty
        ? const LineSplitter().convert(text)
        : [status];
    final evidence = lines.where((line) => !skip.hasMatch(line)).join('\n');
    final state =
        RegExp(
          '已取消|已退订|取消成功|已退票|cancelled|canceled',
          caseSensitive: false,
        ).hasMatch(evidence)
        ? LegState.cancelled
        : RegExp(
            '改签|变更|改期|rescheduled|rebooked',
            caseSensitive: false,
          ).hasMatch(evidence)
        ? LegState.changed
        : LegState.booked;
    String stamp(String names) => read(names).replaceFirst('T', ' ');
    final fromZone = read('出发时区|开始时区|时区|departure time zone|time zone');
    final toZone = read('到达时区|结束时区|arrival time zone');
    final title = [
      flight,
      train,
      room,
      read('名称'),
    ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
    return OrderDraft(kind, state, {
      '订单号': read(
        '订单号|预订号|确认号|booking (?:reference|id)|confirmation number|PNR',
      ),
      '名称': title,
      '出发地': read('出发地|出发站|地址|地点|from|address'),
      '目的地': read('目的地|到达站|to'),
      '开始': stamp(
        kind == LegKind.hotel ? '入住时间|入住|check.in' : '出发时间|起飞时间|departure',
      ),
      '结束': stamp(
        kind == LegKind.hotel ? '退房时间|退房|check.out' : '到达时间|落地时间|arrival',
      ),
      '开始时区': fromZone,
      '结束时区': toZone.isEmpty && kind == LegKind.hotel ? fromZone : toZone,
      '出发航站楼': read('出发航站楼|departure terminal'),
      '到达航站楼': read('到达航站楼|arrival terminal'),
      '登机口': read('登机口|gate'),
      '免费取消': stamp('免费取消期限|免费取消截止|free cancellation until'),
      '来源': source,
      '退改规则': read('退改规则|cancellation policy'),
    });
  }
}
