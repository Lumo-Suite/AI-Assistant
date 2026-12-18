import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'itinerary.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'response_bytes.dart';

typedef _Map = Map<String, dynamic>;
const hotelOrderKey = 'Amadeus酒店订单编号';

Object? _ordered(Object? value) {
  if (value is _Map) {
    return {
      for (final key in value.keys.toList()..sort()) key: _ordered(value[key]),
    };
  }
  if (value is List) return value.map(_ordered).toList();
  return value;
}

String _terms(_Map policies) => jsonEncode(
  _ordered({
    ...policies,
    'paymentType': (policies['paymentType'] as String?)?.toUpperCase(),
  }),
);

String _label(dynamic value, {int limit = 180}) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > limit ||
      RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069]')
          .hasMatch(value)) {
    throw const FormatException('酒店返回的资料不完整');
  }
  return value.trim();
}

String _amount(dynamic value) {
  final text = _label(value);
  if (!RegExp(r'^\d{1,10}(?:\.\d{1,3})?$').hasMatch(text)) {
    throw const FormatException('金额无效');
  }
  return text;
}

class HotelStay {
  HotelStay(
    this.city,
    this.arrival,
    this.departure,
    this.zone, {
    this.adults = 1,
  }) {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(city) || adults < 1 || adults > 9) {
      throw const FormatException('请核对城市三字码和人数');
    }
    instant('$arrival 12:00', zone);
    instant('$departure 12:00', zone);
    nights = DateTime.parse('$departure 00:00Z')
        .difference(DateTime.parse('$arrival 00:00Z'))
        .inDays;
    if (nights < 1 || nights > 30) throw const FormatException('请选择 1 至 30 晚');
  }
  final String city, arrival, departure, zone;
  final int adults;
  late final int nights;
  String get label =>
      '$city · $arrival 至 $departure · $nights 晚 · $adults 人 1 间';
  bool matches(Map<String, dynamic> item) =>
      item['checkInDate'] == arrival &&
      item['checkOutDate'] == departure &&
      (item['roomQuantity'] ?? 1).toString() == '1' &&
      item['guests']?['adults'] == adults &&
      (item['guests']?['childAges'] as List?)?.isNotEmpty != true;
}

String? _cancel(dynamic raw, String currency) {
  if (raw is! _Map) return null;
  final deadline = raw['deadline'];
  if (deadline != null &&
      (deadline is! String ||
          DateTime.tryParse(deadline) == null ||
          !RegExp(r'T\d\d:\d\d.*(Z|[+-]\d\d:\d\d)$').hasMatch(deadline))) {
    return null;
  }
  final fees = <String>[
    if (raw['type'] == 'FULL_STAY') '全额',
    if (raw['amount'] != null) '$currency ${_amount(raw['amount'])}',
    if (raw['percentage'] != null &&
        double.parse(_amount(raw['percentage'])) <= 100)
      '${_amount(raw['percentage'])}%',
    if (raw['numberOfNights'] is int && raw['numberOfNights'] > 0)
      '${raw['numberOfNights']} 晚房费',
  ];
  if (fees.isEmpty) return null;
  final desc = raw['description']?['text'];
  return [
    if (deadline != null) '$deadline 起',
    '取消费 ${fees.join(' · ')}',
    if (desc != null) _label(desc, limit: 1500),
  ].join(' · ');
}

class HotelRate {
  HotelRate._(this.stay, this.live, _Map hotel, _Map item)
    : hotelId = _label(hotel['hotelId']),
      name = _label(hotel['name']),
      id = _label(item['id']),
      room = _label(item['room']['type']),
      currency = _label(item['price']['currency']),
      amount = _amount(
        item['price']['sellingTotal'] ?? item['price']['total'],
      ) {
    if (!RegExp(r'^[A-Z0-9]{2,100}$').hasMatch(id) ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        double.parse(amount) <= 0 ||
        !stay.matches(item)) {
      throw const FormatException('房价与请求不匹配');
    }
    final policies = (item['policies'] ?? {}) as _Map;
    final rules =
        policies['cancellations'] as List? ?? [policies['cancellation']];
    final parsed = rules.map((r) => _cancel(r, currency)).toList();
    final taxes = (item['price']['taxes'] as List?) ?? [];
    final extra = taxes.where((tax) => tax['included'] != true).toList();
    payment = (policies['paymentType'] as String? ?? '').toUpperCase();
    final deadline = policies['holdTime']?['deadline'];
    if (deadline is String &&
        RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d(:00)?$').hasMatch(deadline)) {
      holdUntil = instant(
        deadline.substring(0, 16).replaceFirst('T', ' '),
        stay.zone,
      );
    }
    final times = policies['checkInOut'];
    String time(dynamic raw) =>
        raw is String &&
            RegExp(r'^([01]\d|2[0-3]):[0-5]\d(:00)?$').hasMatch(raw)
        ? raw.substring(0, 5)
        : '';
    checkIn = time(times?['checkIn']);
    checkOut = time(times?['checkOut']);
    final notes = <String>[
      for (final v in [
        item['room']['description']?['text'],
        item['description']?['text'],
        times?['checkInDescription']?['text'],
        times?['checkOutDescription']?['text'],
      ])
        if (v != null) _label(v, limit: 5000),
    ];
    details = [
      stay.label,
      '$name · $hotelId',
      '房型 $room',
      ...notes,
      '整段报价 · $price',
      if (checkIn.isNotEmpty) '入住 $checkIn',
      if (checkOut.isNotEmpty) '退房 $checkOut',
      if (item['boardType'] != null) '餐食 ${_label(item['boardType'])}',
      '付款政策 · ${const {'HOLDTIME': '限时保留', 'DEPOSIT': '需订金', 'PREPAY': '需预付', 'GUARANTEE': '需担保'}[payment] ?? '待核实'}',
      if (deadline != null) '保留至 $deadline ${stay.zone}',
      for (final tax in extra)
        '另计或待核实税费 · ${[tax['code'], tax['currency'] ?? currency, tax['amount'], if (tax['percentage'] != null) '${tax['percentage']}%', tax['pricingFrequency'], tax['pricingMode']].nonNulls.join(' ')}',
      ...parsed.nonNulls,
      if (parsed.isEmpty || parsed.contains(null)) '取消政策待核实',
      '改期请联系酒店确认',
    ].join('\n');
    restriction =
        payment != 'HOLDTIME' ||
            holdUntil == null ||
            policies['guarantee'] != null ||
            policies['prepay'] != null ||
            policies['deposit'] != null
        ? '仅支持明确限时保留且免担保的房型'
        : extra.isNotEmpty
        ? '税费待核实'
        : parsed.isEmpty || parsed.contains(null)
        ? '取消政策不完整'
        : notes.any(
            (v) => RegExp(
              r'credit card required|card is required|non.refundable|不可退款|需担保',
              caseSensitive: false,
            ).hasMatch(v),
          )
        ? '房型条款需人工复核'
        : null;
    terms = _terms(policies);
    signature = jsonEncode(
      _ordered([
        id,
        hotelId,
        name,
        details,
        item['rateCode'],
        item['price'],
        terms,
        item['room'],
      ]),
    );
  }
  final HotelStay stay;
  final bool live;
  final String hotelId, name, id, room, currency, amount;
  String get price => '$currency $amount';
  late final String details, payment, signature, checkIn, checkOut, terms;
  late final String? restriction;
  DateTime? holdUntil;
  String get recordId => sha256
      .convert(
        utf8.encode(jsonEncode([live, hotelId, stay.arrival, stay.departure])),
      )
      .toString();
  bool bookable(DateTime now) => restriction == null && holdUntil!.isAfter(now);
}

class HotelGuest {
  HotelGuest(this.first, this.last, this.email, this.phone);
  final String first, last, email, phone;
  static bool validEmail(String value) =>
      value.length <= 90 &&
      RegExp(r'^[A-Za-z0-9_.+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$')
          .hasMatch(value);
  Map<String, dynamic> body(int id) {
    if (![first, last].every(
          (v) =>
              v.trim().isNotEmpty &&
              RegExp(r'^[A-Za-z一-龥ァ-ヿぁ-ゟ가-힣 -]{1,56}$').hasMatch(v),
        ) ||
        !validEmail(email) ||
        !RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone)) {
      throw const FormatException('请核对住客姓名、邮箱和国际电话');
    }
    return {
      'tid': id,
      'firstName': first,
      'lastName': last,
      'email': email,
      'phone': phone,
    };
  }
}

class HotelBooking {
  HotelBooking(
    this.client,
    this.journal, {
    this.live = false,
    DateTime Function()? clock,
  }) : now = clock ?? DateTime.now;
  final http.Client client;
  final MemoryStore journal;
  final bool live;
  final DateTime Function() now;
  final _issued = <HotelRate>{};
  Future<_Map> _request(
    String token,
    String path, {
    Map<String, String>? query,
    _Map? body,
  }) async {
    if (token.isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请输入本次 Amadeus 访问令牌');
    }
    final request =
        http.Request(
            body == null ? 'GET' : 'POST',
            Uri.https(
              live ? 'api.amadeus.com' : 'test.api.amadeus.com',
              path,
              query,
            ),
          )
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 18));
    if (response.statusCode != (body == null ? 200 : 201)) {
      await response.stream
          .listen(null)
          .cancel()
          .timeout(const Duration(seconds: 2));
      throw FormatException(switch (response.statusCode) {
        401 || 403 => '请核对访问令牌和环境',
        429 => '查询过于频繁，请稍后重试',
        _ => '酒店接口暂不可用（${response.statusCode}）',
      });
    }
    final result = jsonDecode(
      utf8.decode(await responseBytes(response.stream, 4 * 1024 * 1024)),
    ) as _Map;
    if ((result['warnings'] as List?)?.isNotEmpty == true ||
        (result['errors'] as List?)?.isNotEmpty == true) {
      throw const FormatException('服务商返回警告，请重新核对');
    }
    return result;
  }

  Future<Map<String, String>> hotels(HotelStay stay, String token) async {
    _issued.clear();
    if (!instant('${stay.arrival} 23:59', stay.zone).isAfter(now())) {
      throw const FormatException('入住日期已过');
    }
    final response = await _request(
      token,
      '/v1/reference-data/locations/hotels/by-city',
      query: {'cityCode': stay.city, 'radius': '5', 'radiusUnit': 'KM'},
    );
    final choices = <String, String>{};
    for (final h in response['data'] as List) {
      final id = h['hotelId'];
      if (id is! String || !RegExp(r'^[A-Z0-9]{8}$').hasMatch(id)) continue;
      if (h['timeZoneName'] != null && h['timeZoneName'] != stay.zone) continue;
      choices[id] = _label(h['name']);
    }
    return choices;
  }

  List<HotelRate> _rates(HotelStay stay, Set<String> ids, List rows) {
    final results = <HotelRate>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row['available'] != true) continue;
      final hotel = row['hotel'] as _Map;
      if (!ids.contains(hotel['hotelId'])) {
        throw const FormatException('房源与查询酒店不符');
      }
      for (final offer in row['offers'] as List) {
        final rate = HotelRate._(stay, live, hotel, offer);
        if (!seen.add(rate.id)) throw const FormatException('报价编号重复');
        results.add(rate);
      }
    }
    results.sort(
      (a, b) => a.currency == b.currency
          ? double.parse(a.amount).compareTo(double.parse(b.amount))
          : a.currency.compareTo(b.currency),
    );
    return results;
  }

  Future<List<HotelRate>> search(
    HotelStay stay,
    Set<String> ids,
    String token,
  ) async {
    _issued.clear();
    final selected = Set<String>.of(ids);
    if (selected.isEmpty ||
        selected.length > 20 ||
        !selected.every(RegExp(r'^[A-Z0-9]{8}$').hasMatch)) {
      throw const FormatException('每次请选择 1 至 20 家酒店');
    }
    if (!instant('${stay.arrival} 23:59', stay.zone).isAfter(now())) {
      throw const FormatException('入住日期已过');
    }
    final response = await _request(
      token,
      '/v3/shopping/hotel-offers',
      query: {
        'hotelIds': selected.join(','),
        'checkInDate': stay.arrival,
        'checkOutDate': stay.departure,
        'adults': stay.adults.toString(),
        'roomQuantity': '1',
        'bestRateOnly': 'false',
        'includeClosed': 'false',
      },
    );
    final offers = _rates(stay, selected, response['data'] as List);
    _issued.addAll(offers);
    return offers;
  }

  Future<HotelRate> reprice(HotelRate quote, String token) async {
    if (!_issued.remove(quote)) throw const FormatException('报价已失效，请重新查询');
    final response = await _request(
      token,
      '/v3/shopping/hotel-offers/${quote.id}',
    );
    final rates = _rates(quote.stay, {quote.hotelId}, [response['data']]);
    if (rates.length != 1 || rates.single.id != quote.id) {
      throw const FormatException('原报价已不可用，请重新查询');
    }
    final fresh = rates.single;
    _issued.add(fresh);
    return fresh;
  }

  Future<Memory?> reserve(
    HotelRate quote,
    List<HotelGuest> guests,
    String agentEmail,
    String token, {
    required Future<bool> Function(HotelRate) confirm,
    bool Function()? active,
  }) async {
    if (guests.length != quote.stay.adults ||
        !HotelGuest.validEmail(agentEmail)) {
      throw const FormatException('请核对住客人数和旅行代理联系邮箱');
    }
    final body = {
      'data': {
        'type': 'hotel-order',
        'guests': [for (final (i, guest) in guests.indexed) guest.body(i + 1)],
        'travelAgent': {
          'contact': {'email': agentEmail},
        },
        'roomAssociations': [
          {
            'guestReferences': [
              for (var i = 1; i <= guests.length; i++)
                {'guestReference': i.toString()},
            ],
            'hotelOfferId': quote.id,
          },
        ],
      },
    };
    if (!quote.bookable(now())) throw const FormatException('房价不可直接预订');
    final checkedAt = now();
    final fresh = await reprice(quote, token);
    if (fresh.signature != quote.signature || !fresh.bookable(now())) {
      throw const FormatException('房价或条款已变化，请重新查询并核对');
    }
    bool valid() =>
        (active?.call() ?? true) &&
        !now().isBefore(checkedAt) &&
        now().difference(checkedAt) < const Duration(minutes: 5) &&
        fresh.bookable(now());
    if (!valid()) throw const FormatException('报价已失效，请重新查询');
    final id = fresh.recordId;
    if ((await journal.read()).any((r) => r.id == id)) {
      throw const FormatException('该酒店和入住日期已有提交记录，请核对');
    }
    if (!valid() || !await confirm(fresh)) return null;
    if (!valid() || !_issued.remove(fresh)) {
      throw const FormatException('确认已失效，请重新查询');
    }
    final stay = fresh.stay;
    final info = {
      'live': live,
      'hotelId': fresh.hotelId,
      'offerId': fresh.id,
      'details': fresh.details,
      'stay': stay.label,
      'fields': {
        '名称': fresh.name,
        '出发地': '${fresh.name} · ${stay.city}',
        '开始': '${stay.arrival} ${fresh.checkIn}',
        '结束': '${stay.departure} ${fresh.checkOut}',
        '开始时区': stay.zone,
        '结束时区': stay.zone,
        '来源': 'Amadeus · ${fresh.hotelId} · ${fresh.price}',
      },
    };
    final pending = Memory(
      id: id,
      subject: Subject.travel,
      title: fresh.name,
      body: jsonEncode(info),
      date: now(),
      allowed: false,
    );
    await journal.write(null, pending);
    if (!valid()) {
      await journal.write(pending, null);
      throw const FormatException('报价已失效，请重新查询');
    }
    try {
      final response = await _request(
        token,
        '/v2/booking/hotel-orders',
        body: body,
      );
      final order = response['data'] as _Map;
      final booking = (order['hotelBookings'] as List).single as _Map;
      final booked = booking['hotelOffer'] as _Map;
      final price = booked['price'] as _Map;
      final provider =
          (booking['hotelProviderInformation'] as List).single as _Map;
      final number = _label(provider['confirmationNumber']);
      if (order['type'] != 'hotel-order' ||
          booking['bookingStatus'] != 'CONFIRMED' ||
          booking['hotel']['hotelId'] != fresh.hotelId ||
          !stay.matches(booked) ||
          booked['id'] != fresh.id ||
          booked['room']['type'] != fresh.room ||
          (booking['roomAssociations'] as List).single['hotelOfferId'] !=
              fresh.id ||
          price['currency'] != fresh.currency ||
          _amount(price['sellingTotal'] ?? price['total']) != fresh.amount ||
          _terms(booked['policies']) != fresh.terms ||
          (price['taxes'] as List? ?? []).any(
            (tax) => tax['included'] != true,
          ) ||
          !RegExp(r'^[A-Z0-9]{2,16}$').hasMatch(number) ||
          number == 'NONE' ||
          provider['cancellationNumber'] != null) {
        throw const FormatException();
      }
      final saved = pending.change(
        body: jsonEncode({
          ...info,
          'order': _label(order['id']),
          'number': number,
        }),
      );
      await journal.write(pending, saved);
      return saved;
    } catch (_) {
      throw const FormatException('酒店预订结果待核实，请联系服务商，勿重复下单');
    }
  }
}

OrderDraft hotelDraft(Memory row) {
  final info = jsonDecode(row.body);
  if (info['live'] != true || info['number'] == null || info['order'] == null) {
    throw const FormatException('缺少正式预订确认');
  }
  return OrderDraft(LegKind.hotel, LegState.booked, {
    ...Map<String, String>.from(info['fields']),
    '订单号': _label(info['number']),
    hotelOrderKey: _label(info['order']),
  }, warning: '请按酒店确认单核对地址、保留期限、时区和入住退房时间。本机修改不会改变外部预订。');
}
