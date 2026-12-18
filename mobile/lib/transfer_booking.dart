import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'itinerary.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'response_bytes.dart';

typedef _Json = Map<String, dynamic>;

String _text(dynamic value, {int limit = 180}) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > limit ||
      RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(value)) {
    throw const FormatException('服务商资料不完整');
  }
  return value.trim();
}

class TransferRoute {
  TransferRoute(this.from, this.to, this.start, this.zone) {
    if (from == to || ![from, to].every(RegExp(r'^[A-Z]{3}$').hasMatch)) {
      throw const FormatException('请输入不同的出发和到达机场三字码');
    }
    departure = instant(start, zone);
  }
  final String from, to, start, zone;
  late final DateTime departure;
  String get label => '$from → $to · $start $zone';
  String get timestamp => '${start.replaceFirst(" ", "T")}:00';
  Map<String, dynamic> get request => {
    'startLocationCode': from,
    'endLocationCode': to,
    'startDateTime': timestamp,
    'passengers': 1,
    'transferType': 'PRIVATE',
  };
  bool matches(Map<String, dynamic> value) =>
      value['transferType'] == 'PRIVATE' &&
      value['start']?['locationCode'] == from &&
      value['end']?['locationCode'] == to &&
      value['start']?['dateTime'] == timestamp &&
      (value['stopOvers'] as List?)?.isNotEmpty != true;
}

String _price(_Json price) {
  final amount = _text(price['monetaryAmount']);
  final currency = _text(price['currencyCode']);
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
      !RegExp(r'^\d{1,10}(?:\.\d{1,3})?$').hasMatch(amount) ||
      double.parse(amount) <= 0) {
    throw const FormatException('报价金额无效');
  }
  return '$currency $amount';
}

String? _rule(dynamic raw) {
  if (raw is! _Json) return null;
  final fee = raw['feeValue'];
  final unit = const {
    'MINUTES': '分钟',
    'HOURS': '小时',
    'DAYS': '天',
    'YEARS': '年',
  }[raw['metricType']];
  final lo = int.tryParse('${raw['metricMin']}'),
      hi = int.tryParse('${raw['metricMax']}');
  final percent = raw['feeType'] == 'PERCENTAGE';
  final currency = raw['currencyCode'];
  if (unit == null ||
      lo == null ||
      hi == null ||
      lo < 0 ||
      lo >= hi ||
      fee is! String ||
      !RegExp(r'^\d{1,10}(?:\.\d{1,3})?$').hasMatch(fee) ||
      (percent
          ? double.parse(fee) > 100
          : raw['feeType'] != 'VALUE' ||
                currency is! String ||
                !RegExp(r'^[A-Z]{3}$').hasMatch(currency))) {
    return null;
  }
  final desc = raw['ruleDescription'];
  return '提前 $lo 至 $hi $unit · 取消费 ${percent ? "$fee%" : "$currency $fee"}${desc == null ? "" : " · ${_text(desc, limit: 800)}"}';
}

class TransferOffer {
  TransferOffer._(this.route, this.live, this.created, _Json item)
    : id = _text(item['id']),
      provider = _text(item['serviceProvider']['name']),
      code = _text(item['serviceProvider']['code']),
      car = _text(item['vehicle']['description'] ?? item['vehicle']['code']),
      price = _price(item['quotation']),
      estimated = item['quotation']['isEstimated'] != false,
      methods = List<String>.unmodifiable(item['methodsOfPaymentAccepted']),
      settings = List<String>.unmodifiable(
        item['serviceProvider']['settings'] ?? [],
      ),
      rules = List.unmodifiable(
        (item['cancellationRules'] as List? ?? []).map(_rule),
      ),
      terms = item['serviceProvider']['termsUrl'] == null
          ? null
          : _text(item['serviceProvider']['termsUrl'], limit: 1024);
  final TransferRoute route;
  final DateTime created;
  final bool live, estimated;
  final String id, provider, code, car, price;
  final String? terms;
  final List<String> methods, settings;
  final List<String?> rules;
  String? get restriction {
    if (estimated) return '仅有估价';
    if (rules.isEmpty || rules.contains(null)) return '退改资料不完整';
    if (!methods.contains('TRAVEL_ACCOUNT')) return '不支持旅行账户结算';
    if (settings.any(
      (s) => s.endsWith('_REQUIRED') && s != 'FLIGHT_NUMBER_REQUIRED',
    )) {
      return '服务商需要额外资料';
    }
    return null;
  }

  String get details => [
    route.label,
    '私人接送 · 1 人 · $provider',
    car,
    '${estimated ? "估价" : "报价"} · $price',
    ...rules.nonNulls,
    '改签与退款以服务商条款为准',
    ?terms,
  ].join('\n');
  bool valid(DateTime now) =>
      !now.isBefore(created) &&
      now.difference(created) < const Duration(minutes: 5) &&
      route.departure.isAfter(now);
  String get recordId => sha256
      .convert(
        utf8.encode(jsonEncode([live, route.from, route.to, route.start])),
      )
      .toString();
}

class TransferPassenger {
  TransferPassenger(
    this.first,
    this.last,
    this.email,
    this.phone,
    this.account, {
    this.flight = '',
  });
  final String first, last, email, phone, account, flight;
  Map<String, dynamic> body(TransferOffer offer) {
    if ([first, last].any((s) => s.trim().isEmpty || s.length > 80) ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
        !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone) ||
        !RegExp(r'^[\w.:-]{1,80}$').hasMatch(account) ||
        RegExp(r'^\d{13,19}$').hasMatch(account) ||
        ((flight.isNotEmpty ||
                offer.settings.contains('FLIGHT_NUMBER_REQUIRED')) &&
            !RegExp(r'^[A-Z0-9]{2,3}\d{1,4}$').hasMatch(flight))) {
      throw const FormatException('请核对乘客、国际电话、航班号和旅行账户参考号');
    }
    return {
      'data': {
        'passengers': [
          {
            'firstName': first,
            'lastName': last,
            'contacts': {'email': email, 'phoneNumber': phone},
          },
        ],
        if (flight.isNotEmpty) 'flightNumber': flight,
        'payment': {
          'methodOfPayment': 'TRAVEL_ACCOUNT',
          'paymentReference': account,
        },
      },
    };
  }
}

const transferOrderKey = 'Amadeus订单编号';
final _orderId = RegExp(r'^[A-Za-z0-9_=-]+$');

Future<bool> syncCancelledTransfer(MemoryStore store, Memory receipt) async {
  final info = jsonDecode(receipt.body) as _Json;
  final order = _text(info['order']);
  final number = _text(info['number']);
  if (info['live'] != true ||
      info['cancel'] != 'confirmed' ||
      !_orderId.hasMatch(order)) {
    throw const FormatException('缺少正式退订回执');
  }
  final matches = (await store.read())
      .map(Reservation.decode)
      .where(
        (r) =>
            r.current.kind == LegKind.transfer &&
            r.current['订单号'] == number &&
            r.current[transferOrderKey] == order,
      )
      .toList();
  if (matches.isEmpty) return false;
  if (matches.length > 1) throw const FormatException('关联行程重复，请核对');
  final prior = matches.single;
  if (prior.current.state != LegState.cancelled) {
    final next = Leg(
      LegKind.transfer,
      LegState.cancelled,
      prior.current.fields,
    );
    await store.write(prior.record, Reservation.revise(next, prior: prior));
  }
  return true;
}

class TransferBooking {
  TransferBooking(
    this.client,
    this.journal, {
    this.live = false,
    DateTime Function()? clock,
  }) : now = clock ?? DateTime.now;
  final http.Client client;
  final MemoryStore journal;
  final bool live;
  final DateTime Function() now;
  final _issued = <TransferOffer>{};
  Future<_Json> _post(
    String token,
    String path,
    _Json body, {
    String? offer,
    String? cancellation,
  }) async {
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请填写本次访问令牌');
    }
    final uri = Uri.https(
      live ? 'api.amadeus.com' : 'test.api.amadeus.com',
      path,
      cancellation != null
          ? {'confirmNbr': cancellation}
          : offer == null
          ? null
          : {'offerId': offer},
    );
    final req = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      })
      ..bodyBytes = cancellation == null ? utf8.encode(jsonEncode(body)) : [];
    final response = await client
        .send(req)
        .timeout(const Duration(seconds: 18));
    if (response.statusCode != (offer == null ? 200 : 201)) {
      await response.stream
          .listen(null)
          .cancel()
          .timeout(const Duration(seconds: 2));
      throw FormatException(switch (response.statusCode) {
        401 || 403 => '授权无效，请检查环境和令牌',
        429 => '查询过于频繁，请稍后再试',
        _ => '接送服务暂不可用（${response.statusCode}）',
      });
    }
    return jsonDecode(
      utf8.decode(await responseBytes(response.stream, 2 * 1024 * 1024)),
    ) as _Json;
  }

  Future<Memory?> cancel(
    Memory record,
    String token, {
    required Future<bool> Function() confirm,
  }) async {
    final info = jsonDecode(record.body) as _Json;
    final number = _text(info['number']);
    final order = _text(info['order']);
    if (info['live'] != live ||
        info['cancel'] != null ||
        !_orderId.hasMatch(order)) {
      throw const FormatException('订单环境或状态不允许退订');
    }
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请填写本次访问令牌');
    }
    if (!await confirm()) return null;
    if (!(await journal.read()).any(
      (r) => r.id == record.id && r.revision == record.revision,
    )) {
      throw const FormatException('订单已变化，请刷新后核对');
    }
    final pending = record.change(
      body: jsonEncode({...info, 'cancel': 'pending'}),
    );
    await journal.write(record, pending);
    try {
      final result = await _post(
        token,
        '/v1/ordering/transfer-orders/$order/transfers/cancellation',
        {},
        cancellation: number,
      );
      if (result['data']?['confirmNbr'] != number ||
          result['data']?['reservationStatus'] != 'CANCELLED' ||
          (result['warnings'] as List?)?.isNotEmpty == true) {
        throw const FormatException();
      }
      final saved = pending.change(
        body: jsonEncode({...info, 'cancel': 'confirmed'}),
      );
      await journal.write(pending, saved);
      return saved;
    } catch (_) {
      throw const FormatException('退订结果待核实，请联系服务商，勿重复提交');
    }
  }

  Future<List<TransferOffer>> search(TransferRoute route, String token) async {
    _issued.clear();
    final created = now();
    if (!route.departure.isAfter(created)) {
      throw const FormatException('请选择未来的出发时间');
    }
    final response = await _post(
      token,
      '/v1/shopping/transfer-offers',
      route.request,
    );
    final rows = response['data'] as List;
    final offers = <TransferOffer>[];
    final ids = <String>{};
    for (final item in rows) {
      try {
        if (item['type'] != 'transfer-offer' || !route.matches(item)) continue;
        final quote = TransferOffer._(route, live, created, item);
        if (!ids.add(quote.id)) throw const FormatException('重复的报价编号');
        offers.add(quote);
      } on TypeError {
        continue;
      }
    }
    if (rows.isNotEmpty && offers.isEmpty) {
      throw const FormatException('没有与行程一致的可核对报价');
    }
    if ((response['warnings'] as List?)?.isNotEmpty == true) {
      throw const FormatException('服务商返回警告，请联系服务商核实');
    }
    _issued.addAll(offers);
    return offers;
  }

  Future<Memory?> reserve(
    TransferOffer offer,
    TransferPassenger passenger,
    String token, {
    required Future<bool> Function() confirm,
  }) async {
    final body = passenger.body(offer);
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请填写本次访问令牌');
    }
    if (offer.restriction != null ||
        offer.live != live ||
        !offer.valid(now()) ||
        !_issued.contains(offer)) {
      throw const FormatException('报价已失效或无法预订，请重新查询');
    }
    if (!await confirm()) return null;
    if (!offer.valid(now()) || !_issued.remove(offer)) {
      throw const FormatException('报价已失效或已提交');
    }
    final route = offer.route;
    final details = {
      'live': live,
      'route': route.label,
      'quote': offer.id,
      'details': offer.details,
      'fields': {
        '出发地': route.from,
        '目的地': route.to,
        '开始': route.start,
        '开始时区': route.zone,
        '名称': offer.provider,
        '来源': 'Amadeus · ${offer.price}',
      },
    };
    final pending = Memory(
      id: offer.recordId,
      subject: Subject.travel,
      title: offer.provider,
      date: now(),
      body: jsonEncode(details),
      allowed: false,
    );
    // Reserve the route before sending. A timeout is not proof of failure.
    if ((await journal.read()).any((r) => r.id == pending.id)) {
      throw const FormatException('该班次已有提交记录，请核对后再操作');
    }
    await journal.write(null, pending);
    if (!offer.valid(now())) {
      await journal.write(pending, null);
      throw const FormatException('报价已过期，请重新查询');
    }
    try {
      final response = await _post(
        token,
        '/v1/ordering/transfer-orders',
        body,
        offer: offer.id,
      );
      final data = response['data'] as _Json;
      final booked = (data['transfers'] as List).single as _Json;
      if (data['type'] != 'transfer-order' ||
          booked['status'] != 'CONFIRMED' ||
          booked['offerId'] != offer.id ||
          !route.matches(booked) ||
          booked['serviceProvider']['code'] != offer.code ||
          booked['methodOfPayment'] != 'TRAVEL_ACCOUNT' ||
          _price(booked['quotation']) != offer.price ||
          booked['quotation']['isEstimated'] == true ||
          (response['warnings'] as List?)?.isNotEmpty == true) {
        throw const FormatException();
      }
      final saved = pending.change(
        body: jsonEncode({
          ...details,
          'order': _text(data['id']),
          'number': _text(booked['confirmNbr']),
        }),
      );
      await journal.write(pending, saved);
      return saved;
    } catch (_) {
      throw const FormatException('订单结果待核实，请联系服务商核对，勿重复提交');
    }
  }
}
