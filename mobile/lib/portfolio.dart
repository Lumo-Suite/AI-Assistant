import 'dart:math' as math;

import 'package:uuid/uuid.dart';

import 'money_plan.dart';

enum Product {
  equity('股票'),
  fund('基金'),
  gold('黄金'),
  crypto('数字资产'),
  mortgage('房贷'),
  auto('车贷'),
  instalment('分期');

  const Product(this.label);
  final String label;
  bool get loan => this == mortgage || this == auto || this == instalment;
}

sealed class Contract {
  Contract({
    String? id,
    required this.name,
    required this.kind,
    required this.date,
  }) : id = id ?? const Uuid().v4() {
    if (this.id.isEmpty || name.trim().isEmpty) {
      throw const FormatException('请填写名称');
    }
  }
  final String id, name;
  final Product kind;
  final DateTime date;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'date': date.toIso8601String(),
  };
  factory Contract.decode(Map<String, dynamic> m) {
    final kind = Product.values.byName(m['kind']);
    final date = DateTime.parse(m['date']);
    if (m['id'] == null || date.toIso8601String() != m['date']) {
      throw const FormatException('日期或编号无效');
    }
    if (kind.loan) {
      return Loan(
        id: m['id'],
        name: m['name'],
        kind: kind,
        date: date,
        principal: m['principal'],
        months: m['months'],
        annual: m['annual'],
        extra: m['extra'],
        when: m['when'],
      );
    }
    return Holding(
      id: m['id'],
      name: m['name'],
      kind: kind,
      date: date,
      quantity: m['quantity'],
      cost: m['cost'],
      price: m['price'],
      source: m['source'],
    );
  }
}

class Holding extends Contract {
  Holding({
    super.id,
    required super.name,
    required super.kind,
    required super.date,
    required this.quantity,
    required this.cost,
    required this.price,
    required this.source,
  }) {
    if (kind.loan ||
        quantity <= 0 ||
        quantity >= 1000000000000 ||
        cost <= 0 ||
        cost > 99999999999 ||
        price < 0 ||
        price >= 1000000000000 ||
        source.trim().isEmpty) {
      throw const FormatException('请核对持仓和报价来源');
    }
    if (value > 99999999999) throw const FormatException('市值超出范围');
  }
  final int quantity, cost, price;
  final String source;
  int get value => roundedProduct(quantity, price, 10000000000);
  int get gain => value - cost;
  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'quantity': quantity,
    'cost': cost,
    'price': price,
    'source': source,
  };
}

typedef Instalment = ({
  DateTime date,
  int principal,
  int interest,
  int extra,
  int balance,
});

class Loan extends Contract {
  Loan({
    super.id,
    required super.name,
    required super.kind,
    required super.date,
    required this.principal,
    required this.months,
    required this.annual,
    this.extra = 0,
    this.when = 0,
  }) {
    if (!kind.loan ||
        principal < months ||
        principal > 99999999999 ||
        months < 1 ||
        months > 600 ||
        annual < 0 ||
        annual > 10000) {
      throw const FormatException('请检查本金、期数（1 至 600）和年利率（0 至 100%）');
    }
    if (extra < 0 ||
        extra > principal ||
        extra == 0 && when != 0 ||
        extra > 0 && (when < 1 || when >= months)) {
      throw const FormatException('提前还款期次或金额无效');
    }
    if (extra > 0 &&
        (schedule.length < when || schedule[when - 1].extra != extra)) {
      throw const FormatException('提前还款超过当期剩余本金');
    }
  }
  final int principal, months, annual, extra, when;
  int get payment {
    if (annual == 0) return (principal / months).round();
    final rate = annual / 120000;
    return (principal * rate / (1 - math.pow(1 + rate, -months))).round();
  }

  List<Instalment> _schedule(bool includeExtra) {
    final rows = <Instalment>[];
    final fixed = payment;
    var balance = principal;
    for (var i = 1; i <= months && balance > 0; i++) {
      final interest = roundedProduct(balance, annual, 120000);
      final applied = i == months
          ? balance
          : math.min(balance, math.max(0, fixed - interest));
      balance -= applied;
      final extraAmount = includeExtra && i == when
          ? math.min(extra, balance)
          : 0;
      balance -= extraAmount;
      final lastDay = DateTime(date.year, date.month + i, 0);
      rows.add((
        date: DateTime(
          lastDay.year,
          lastDay.month,
          math.min(lastDay.day, date.day),
        ),
        principal: applied,
        interest: interest,
        extra: extraAmount,
        balance: balance,
      ));
    }
    return rows;
  }

  late final schedule = List<Instalment>.unmodifiable(_schedule(true));
  int get interest => schedule.fold<int>(0, (n, row) => n + row.interest);
  int get saved => extra == 0
      ? 0
      : _schedule(false).fold<int>(0, (n, row) => n + row.interest) - interest;
  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'principal': principal,
    'months': months,
    'annual': annual,
    'extra': extra,
    'when': when,
  };
}
