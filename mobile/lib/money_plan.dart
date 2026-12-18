import 'package:uuid/uuid.dart';

import 'actions.dart';

enum Currency {
  cny('人民币'),
  usd('美元'),
  hkd('港币'),
  jpy('日元'),
  eur('欧元'),
  gbp('英镑');

  const Currency(this.label);
  final String label;
  String get code => name.toUpperCase();
  int get scale => this == jpy ? 1 : 100;
  int parse(String value) {
    if (scale == 100) return parseCents(value);
    if (!RegExp(r'^[0-9]{1,9}$').hasMatch(value.trim()) ||
        int.parse(value.trim()) == 0) {
      throw const FormatException('日元金额须为正整数');
    }
    return int.parse(value.trim());
  }

  String format(int value) => '$code ${scale == 1 ? value : yuan(value)}';
}

int millionths(String input) {
  final match = RegExp(r'^(\d{1,6})(?:\.(\d{1,6}))?$').firstMatch(input.trim());
  if (match == null) throw const FormatException('请输入正数，最多六位小数');
  final n =
      int.parse(match[1]!) * 1000000 +
      int.parse((match[2] ?? '').padRight(6, '0'));
  if (n <= 0) throw const FormatException('数值应大于 0');
  return n;
}

String decimal(int value) =>
    '${value ~/ 1000000}.${(value % 1000000).toString().padLeft(6, "0")}'
        .replaceFirst(RegExp(r'\.?0+$'), '');

// BigInt keeps the intermediate product exact on native platforms and web.
int roundedProduct(int a, int b, int divisor) {
  final numerator = BigInt.from(a.abs()) * BigInt.from(b.abs());
  final result =
      (numerator + BigInt.from(divisor ~/ 2)) ~/ BigInt.from(divisor);
  if (result > BigInt.from(9007199254740991)) {
    throw const FormatException('金额超过范围');
  }
  return a.sign * b.sign * result.toInt();
}

enum PlanType {
  expense('支出'),
  income('收入'),
  saving('储蓄'),
  home('买房'),
  car('买车'),
  trip('旅行');

  const PlanType(this.label);
  final String label;
  bool get goal => this != expense && this != income;
}

enum TripClaim {
  personal('自费'),
  pending('待提交'),
  submitted('已提交'),
  paid('已回款'),
  rejected('已退回');

  const TripClaim(this.label);
  final String label;
}

class TripLink {
  TripLink(
    this.id, {
    this.order = '',
    this.legId,
    this.receipt = '',
    this.claim = TripClaim.personal,
  }) {
    if (id.isEmpty ||
        legId != null && (legId!.isEmpty || order.trim().isEmpty) ||
        order.length > 100 ||
        receipt.length > 100 ||
        claim != TripClaim.personal && receipt.trim().isEmpty) {
      throw const FormatException('请核对旅行和报销凭证号');
    }
  }
  final String id, order, receipt;
  final String? legId;
  final TripClaim claim;
  String get key => receipt.trim().toUpperCase();
  Map<String, dynamic> toJson() => {
    'id': id,
    'order': order,
    if (legId != null) 'legId': legId,
    'receipt': receipt,
    'claim': claim.name,
  };
  factory TripLink.decode(Map<String, dynamic> j) => TripLink(
    j['id'],
    order: j['order'],
    legId: j['legId'],
    receipt: j['receipt'],
    claim: TripClaim.values.byName(j['claim']),
  );
}

class MoneyPlan {
  MoneyPlan({
    String? id,
    required this.type,
    required this.name,
    required this.date,
    required this.currency,
    required this.amount,
    this.saved = 0,
    this.rate,
    this.source = '',
    this.trip,
  }) : id = id ?? const Uuid().v4() {
    if (trip != null && type != PlanType.expense) {
      throw const FormatException('仅支出可关联旅行预算');
    }
    if (this.id.isEmpty || name.trim().isEmpty) {
      throw const FormatException('请填写名称');
    }
    if (amount <= 0 ||
        amount >= currency.scale * 1000000000 ||
        saved < 0 ||
        saved >= currency.scale * 1000000000 ||
        (!type.goal && saved != 0)) {
      throw const FormatException('金额超出范围');
    }
    if (rate != null &&
        (rate! <= 0 ||
            rate! >= 1000000000000 ||
            currency == Currency.cny ||
            type.goal ||
            source.trim().isEmpty)) {
      throw const FormatException('请核对汇率和来源');
    }
    if (rate == null && source.isNotEmpty) throw const FormatException('请填写汇率');
    if (!type.goal && (cny?.abs() ?? 0) > 99999999999) {
      throw const FormatException('折算金额超过范围');
    }
  }
  final String id, name, source;
  final TripLink? trip;
  final PlanType type;
  final DateTime date;
  final Currency currency;
  final int amount, saved;
  final int? rate;
  int get signed => type == PlanType.expense ? -amount : amount;
  int? get cny => type.goal
      ? null
      : currency == Currency.cny
      ? signed
      : rate == null
      ? null
      : roundedProduct(signed, rate!, currency.scale * 10000);
  int get remaining => amount > saved ? amount - saved : 0;
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'date': isoDay(date),
    'currency': currency.name,
    'amount': amount,
    'saved': saved,
    'rate': rate,
    'source': source,
    if (trip != null) 'trip': trip,
  };
  factory MoneyPlan.decode(Map<String, dynamic> data) {
    final date = DateTime.parse(data['date']);
    if (isoDay(date) != data['date'] || data['id'] == null) {
      throw const FormatException('计划记录无效');
    }
    return MoneyPlan(
      id: data['id'],
      type: PlanType.values.byName(data['type']),
      name: data['name'],
      date: date,
      currency: Currency.values.byName(data['currency']),
      amount: data['amount'],
      saved: data['saved'],
      rate: data['rate'],
      source: data['source'],
      trip: data['trip'] == null ? null : TripLink.decode(data['trip']),
    );
  }
}

void validateTrips(Iterable<MoneyPlan> plans, Iterable<String> vouchers) {
  final targets = {
    for (final p in plans)
      if (p.type == PlanType.trip && p.currency == Currency.cny) p.id,
  };
  final keys = vouchers.toSet();
  for (final p in plans) {
    final link = p.trip;
    if (link == null) continue;
    if (!targets.contains(link.id)) throw const FormatException('请先移除关联的旅行支出');
    if (link.key.isNotEmpty && !keys.add(link.key)) {
      throw const FormatException('凭证号已关联其他支出');
    }
  }
}

class ExchangeTotals {
  ExchangeTotals(Iterable<MoneyPlan> values) {
    for (final item in values.where((p) => !p.type.goal)) {
      original.update(
        item.currency,
        (n) => n + item.signed,
        ifAbsent: () => item.signed,
      );
      final value = item.cny;
      if (value == null) {
        missing++;
      } else {
        net += value;
      }
    }
  }
  final original = <Currency, int>{};
  int missing = 0, net = 0;
}
