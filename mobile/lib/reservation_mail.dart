import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/mime.dart';
import 'package:html/dom.dart' show Element;
import 'package:html/parser.dart' as html;

import 'inbox.dart';
import 'itinerary.dart';

typedef _Object = Map<String, dynamic>;
_Object _map(Object? value) => value is _Object ? value : const {};
String _text(Object? value) {
  if (value is int) return '$value';
  if (value is! String || value.length > 300) return '';
  return value.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _name(Object? value) => _text(_map(value)['name'] ?? value);
String _place(Object? value) {
  final address = _map(value)['address'];
  final parts = _map(address);
  return [
    _name(value),
    if (address is String) _text(address),
    for (final k in [
      'streetAddress',
      'addressLocality',
      'addressRegion',
      'postalCode',
      'addressCountry',
    ])
      _name(parts[k]),
  ].where((s) => s.isNotEmpty).join(', ');
}

Iterable<_Object> _nodes(Object? value, [int depth = 0]) sync* {
  if (depth > 8) return;
  if (value is List) {
    for (final entry in value) {
      yield* _nodes(entry, depth + 1);
    }
  } else if (value is _Object) {
    yield value;
    for (final key in ['@graph', 'subReservation', 'itemListElement', 'item']) {
      if (value.containsKey(key)) yield* _nodes(value[key], depth + 1);
    }
  }
}

({String local, String zone}) _stamp(Object? value) {
  final raw = _text(value);
  final m = RegExp(
    r'^(\d{4}-\d\d-\d\d)[T ](\d\d:\d\d)(?::00(?:\.0+)?)?(Z|[+-]\d\d:?\d\d)?$',
  ).firstMatch(raw);
  if (m == null) return (local: raw, zone: '');
  var off = m[3] ?? '';
  if (off.length == 5) off = off.replaceRange(3, 3, ':');
  return (
    local: [m[1], m[2]].join(' '),
    zone: switch (off) {
      '' || '-00:00' => '',
      'Z' || '+00:00' => 'UTC',
      _ => 'UTC$off',
    },
  );
}

String _code(Object? value) {
  final code = _text(_map(value)['iataCode']).toUpperCase();
  return RegExp(r'^[A-Z]{3}$').hasMatch(code) ? code : _name(value);
}

String _flight(_Object trip) {
  final number = _text(trip['flightNumber']);
  final airline = _text(_map(trip['airline'] ?? trip['provider'])['iataCode'])
      .toUpperCase();
  if (RegExp(r'^\d{1,4}[A-Za-z]?$').hasMatch(number) &&
      RegExp(r'^[A-Z0-9]{2}$').hasMatch(airline)) {
    return '$airline$number';
  }
  return number;
}

const _kinds = {
  'FlightReservation': LegKind.flight,
  'TrainReservation': LegKind.rail,
  'LodgingReservation': LegKind.hotel,
  'RentalCarReservation': LegKind.rental,
  'TaxiReservation': LegKind.transfer,
};

String _type(Object? v) {
  final value = _text(_map(v)['@id'] ?? v);
  if (!value.contains('/')) return value;
  final match = RegExp(r'^https?://(?:www\.)?schema\.org/([A-Za-z]+)$')
      .firstMatch(value);
  return match?[1] ?? '';
}

// Keep microdata within its owning itemscope. Passenger, ticket and action
// subtrees are deliberately excluded, even when they contain familiar names.
const _orderKeys = {
  'reservationNumber',
  'reservationId',
  'bookingReference',
  'reservationStatus',
  'reservationFor',
  'checkinTime',
  'checkInTime',
  'checkoutTime',
  'checkOutTime',
  'freeCancellationUntil',
  'cancellationPolicy',
  'pickupTime',
  'dropoffTime',
  'pickupLocation',
  'dropoffLocation',
  'provider',
};
const _legKeys = {
  'flightNumber',
  'trainNumber',
  'trainName',
  'name',
  'provider',
  'airline',
  'departureAirport',
  'arrivalAirport',
  'arrivalTime',
  'departureTime',
  'departureTerminal',
  'arrivalTerminal',
  'departureGate',
  'departureStation',
  'arrivalStation',
  'address',
  'iataCode',
  'streetAddress',
  'addressLocality',
  'addressRegion',
  'postalCode',
  'addressCountry',
};

_Object _microdata(Element scope, int depth, Set<String> issues) {
  final values = <String, dynamic>{};
  if (depth > 6) {
    issues.add('嵌套资料待核对');
    return values;
  }
  final allowed = depth == 0 ? _orderKeys : _legKeys;
  final pending = scope.children.reversed.toList();
  while (pending.isNotEmpty) {
    final child = pending.removeLast();
    if (const {
      'script',
      'style',
      'template',
      'noscript',
    }.contains(child.localName)) {
      continue;
    }
    final properties = (child.attributes['itemprop'] ?? '').trim().split(
      RegExp(r'\s+'),
    );
    final nested = child.attributes.containsKey('itemscope');
    if (!nested) pending.addAll(child.children.reversed);
    for (final key in properties.where(allowed.contains).toSet()) {
      final dynamic value;
      if (nested) {
        value = _microdata(child, depth + 1, issues);
      } else {
        value = _text(switch (child.localName) {
          'meta' => child.attributes['content'],
          'time' => child.attributes['datetime'] ?? child.text,
          'link' ||
          'a' when key == 'reservationStatus' => child.attributes['href'],
          'data' => child.attributes['value'],
          _ => child.text,
        });
      }
      if (key == 'reservationFor') {
        final legs =
            values.putIfAbsent(key, () => <_Object>[]) as List<_Object>;
        if (value is _Object) {
          if (legs.length < 50) {
            legs.add(value);
          } else {
            issues.add(_overflow);
          }
        }
      } else if (values.containsKey(key) &&
          jsonEncode(values[key]) != jsonEncode(value)) {
        issues.add('同一字段出现不同值');
      } else {
        values[key] = value;
      }
    }
  }
  return values;
}

OrderDraft _draft(_Object order, _Object trip, LegKind kind, String source) {
  final hotel = kind == LegKind.hotel;
  final car = kind == LegKind.rental || kind == LegKind.transfer;
  final start = _stamp(
    hotel
        ? order['checkinTime'] ?? order['checkInTime']
        : car
        ? order['pickupTime']
        : trip['departureTime'],
  );
  final end = _stamp(
    hotel
        ? order['checkoutTime'] ?? order['checkOutTime']
        : car
        ? order['dropoffTime']
        : trip['arrivalTime'],
  );
  final status = _type(order['reservationStatus']);
  final state = switch (status) {
    'ReservationCancelled' ||
    'ReservationCanceled' ||
    'Cancelled' ||
    'Canceled' => LegState.cancelled,
    'ReservationModified' ||
    'ReservationRescheduled' ||
    'Modified' ||
    'Rescheduled' => LegState.changed,
    _ => LegState.booked,
  };
  final deadline = _stamp(order['freeCancellationUntil']);
  var cancelAt = deadline.local;
  if (deadline.zone.isNotEmpty && deadline.zone != start.zone) {
    try {
      final offset = fixedOffset(start.zone);
      cancelAt = offset == null
          ? ''
          : localStamp(instant(deadline.local, deadline.zone).add(offset));
    } on FormatException {
      cancelAt = '';
    }
  }
  final from = switch (kind) {
    LegKind.hotel => _place({'address': trip['address']}),
    LegKind.flight => _code(trip['departureAirport']),
    LegKind.rail => _name(trip['departureStation']),
    _ => _place(order['pickupLocation']),
  };
  final to = switch (kind) {
    LegKind.hotel => '',
    LegKind.flight => _code(trip['arrivalAirport']),
    LegKind.rail => _name(trip['arrivalStation']),
    _ => _place(order['dropoffLocation']),
  };
  final train = _text(trip['trainNumber'] ?? trip['trainName']);
  final title = switch (kind) {
    LegKind.flight => _flight(trip),
    LegKind.rail =>
      train.isEmpty && from.isNotEmpty && to.isNotEmpty ? '$from → $to' : train,
    LegKind.transfer => _name(trip['provider'] ?? order['provider']),
    _ => _name(trip),
  };
  final fields = {
    '订单号': _text(
      order['reservationId'] ??
          order['reservationNumber'] ??
          order['bookingReference'],
    ),
    '名称': title,
    '出发地': from,
    '目的地': to,
    '开始': start.local,
    '结束': end.local,
    '开始时区': start.zone,
    '结束时区': end.zone,
    '出发航站楼': _text(trip['departureTerminal']),
    '到达航站楼': _text(trip['arrivalTerminal']),
    '登机口': _text(trip['departureGate']),
    '退改规则': _text(order['cancellationPolicy']),
    '免费取消': cancelAt,
    '来源': source,
  };
  final issues = <String>[
    if (!const {'ReservationConfirmed', 'Confirmed'}.contains(status) &&
        state == LegState.booked)
      '预订状态未确认',
    if (deadline.local.isNotEmpty && cancelAt.isEmpty) '免费取消时间待核对',
  ];
  try {
    Leg(kind, state, fields);
  } on FormatException catch (e) {
    issues.add(e.message);
  }
  return OrderDraft(
    kind,
    state,
    fields,
    warning: issues.isEmpty ? null : issues.join(' · '),
  );
}

const _overflow = '邮件超过 50 段，请核对完整订单';

List<OrderDraft> structuredOrders(String markup, String source) {
  if (markup.length > 8 * 1024 * 1024 ||
      !RegExp('ld\\+json|itemscope', caseSensitive: false).hasMatch(markup)) {
    return [];
  }
  final document = html.parse(markup);
  final result = <String, OrderDraft>{};
  bool truncated = false;
  List<OrderDraft> finish() => [
    for (final d in result.values)
      if (!truncated)
        d
      else
        OrderDraft(
          d.kind,
          d.state,
          d.fields,
          warning: [?d.warning, _overflow].join(' · '),
        ),
  ];
  void add(_Object node, LegKind kind, Set<String> issues) {
    final data = node['reservationFor'];
    for (final leg in data is List && data.isNotEmpty ? data : [data]) {
      final draft = _draft(node, _map(leg), kind, source);
      if (draft.fields['订单号']!.isEmpty && draft.fields['名称']!.isEmpty) continue;
      final key = jsonEncode([kind.name, draft.state.name, draft.fields]);
      if (result.length == 50 && !result.containsKey(key)) {
        truncated = true;
        return;
      }
      final warnings = {?result[key]?.warning, ?draft.warning, ...issues};
      result[key] = warnings.isEmpty
          ? draft
          : OrderDraft(
              kind,
              draft.state,
              draft.fields,
              warning: warnings.join(' · '),
            );
    }
  }

  for (final script in document.querySelectorAll('script[type]')) {
    if (script.attributes['type']!.split(';').first.trim().toLowerCase() !=
        'application/ld+json') {
      continue;
    }
    final raw = script.text;
    if (raw.length > 512 * 1024) continue;
    try {
      for (final node in _nodes(jsonDecode(raw))) {
        final kind = _kinds[_type(node['@type'])];
        if (kind == null) continue;
        add(node, kind, {});
        if (truncated) return finish();
      }
    } on FormatException {
      continue;
    }
  }
  for (final element in document.querySelectorAll('[itemscope][itemtype]')) {
    final kind = _kinds[_type(element.attributes['itemtype'])];
    if (kind == null) continue;
    final issues = <String>{};
    final order = _microdata(element, 0, issues);
    if (issues.remove(_overflow)) truncated = true;
    add(order, kind, issues);
    if (truncated) break;
  }
  return finish();
}

List<OrderDraft> structuredMailOrders(MimeMessage message, String source) {
  final markup = message.decodeTextHtmlPart();
  if (markup == null) return [];
  final structured = structuredOrders(markup, source);
  if (structured.isEmpty) return structured;
  final states = <LegState>{
    for (final section in [message.decodeSubject() ?? '', messageText(message)])
      OrderDraft.parse(section, source).state,
  }..remove(LegState.booked);
  if (states.isEmpty) return structured;
  return [
    for (final d in structured)
      if (states.length == 1 && states.contains(d.state))
        d
      else
        OrderDraft(
          d.kind,
          d.state,
          d.fields,
          warning: [?d.warning, '邮件中有取消或变更提示，请核对订单状态'].join(' · '),
        ),
  ];
}

List<OrderDraft> reservationDrafts(MimeMessage message, String source) {
  final structured = structuredMailOrders(message, source);
  if (structured.isNotEmpty) return structured;
  return OrderDraft.parseAll(
    [message.decodeSubject() ?? '', messageText(message)].join('\n'),
    source,
  );
}

List<OrderDraft> emlDrafts(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) {
    throw const FormatException('请选择 8 MB 以内的邮件');
  }
  final message = MimeMessage.parseFromData(bytes);
  final subject = _text(message.decodeSubject());
  final drafts = reservationDrafts(
    message,
    subject.isEmpty ? '本机邮件 · 无主题' : '本机邮件 · $subject',
  );
  if (!drafts.any(
    (d) => ['订单号', '名称', '开始'].any((k) => d.fields[k]?.isNotEmpty == true),
  )) {
    throw const FormatException('邮件中未识别到预订信息');
  }
  return drafts;
}
