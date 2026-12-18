import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'actions.dart';
import 'money_plan.dart';
import 'portfolio.dart';

const expense = ['餐饮', '交通', '居住', '购物', '旅行', '健康', '教育', '其他'];
const income = ['工资', '奖金', '兼职', '其他收入'];

class Refund {
  const Refund(this.cents, this.date, {this.arrived = false});
  final int cents;
  final DateTime date;
  final bool arrived;
  Map<String, dynamic> toJson() => {
    'cents': cents,
    'date': isoDay(date),
    'arrived': arrived,
  };
  factory Refund.decode(Map<String, dynamic> data) {
    final date = DateTime.parse(data['date']);
    if (isoDay(date) != data['date']) throw const FormatException('退款日期无效');
    return Refund(data['cents'], date, arrived: data['arrived']);
  }
}

enum ClaimStatus {
  draft('待提交'),
  submitted('已提交'),
  approved('已批准'),
  paid('已回款'),
  rejected('已退回');

  const ClaimStatus(this.label);
  final String label;
}

class Voucher {
  const Voucher(
    this.number,
    this.date,
    this.merchant, {
    this.project = '',
    this.deduction = '',
    this.status = ClaimStatus.draft,
  });
  final String number, merchant, project, deduction;
  final DateTime date;
  final ClaimStatus status;
  String get key => number.trim().toUpperCase();
  Voucher update(String project, ClaimStatus status, {String? deduction}) =>
      Voucher(
        number,
        date,
        merchant,
        project: project.trim(),
        status: status,
        deduction: deduction?.trim() ?? this.deduction,
      );
  Map<String, dynamic> toJson() => {
    'number': number,
    'date': isoDay(date),
    'merchant': merchant,
    'project': project,
    if (deduction.isNotEmpty) 'deduction': deduction,
    'status': status.name,
  };
  factory Voucher.decode(Map<String, dynamic> data) {
    final v = Voucher(
      data['number'],
      DateTime.parse(data['date']),
      data['merchant'],
      project: data['project'],
      deduction: data['deduction'] ?? '',
      status: ClaimStatus.values.byName(data['status']),
    );
    if (v.key.isEmpty || isoDay(v.date) != data['date']) {
      throw const FormatException('发票记录无效');
    }
    return v;
  }
}

class StatementProof {
  const StatementProof(this.id, this.date, this.note, this.reference);
  final String id, note;
  final String? reference;
  final DateTime date;
  Map<String, dynamic> toJson() => {
    'id': id,
    'date': isoDay(date),
    'note': note,
    'reference': reference,
  };
  factory StatementProof.decode(Map<String, dynamic> data) {
    final p = StatementProof(
      data['id'],
      DateTime.parse(data['date']),
      data['note'],
      data['reference'],
    );
    if (p.id.isEmpty || isoDay(p.date) != data['date']) {
      throw const FormatException('对账凭据无效');
    }
    return p;
  }
}

class Bill {
  Bill(
    this.date,
    this.category,
    this.cents,
    this.note, {
    String? id,
    this.refunds = const [],
    this.accountId,
    this.voucher,
    this.reference,
    this.proofs = const [],
  }) : id = id ?? const Uuid().v4();
  final DateTime date;
  final int cents;
  final String category, note, id;
  final List<Refund> refunds;
  final String? accountId;
  final Voucher? voucher;
  final String? reference;
  final List<StatementProof> proofs;
  Bill withVoucher(Voucher? value) => _copy(value, proofs);
  Bill withProofs(List<StatementProof> next) => _copy(voucher, next);
  Bill _copy(Voucher? value, List<StatementProof> next) => Bill(
    date,
    category,
    cents,
    note,
    id: id,
    accountId: accountId,
    refunds: refunds,
    reference: reference,
    voucher: value,
    proofs: next,
  );
  int get remaining => -cents - refunds.fold<int>(0, (n, r) => n + r.cents);
  int get netCents =>
      cents +
      refunds.where((r) => r.arrived).fold<int>(0, (n, r) => n + r.cents);
  Bill withRefunds(List<Refund> next) {
    final result = Bill(
      date,
      category,
      cents,
      note,
      id: id,
      refunds: List.unmodifiable(next),
      accountId: accountId,
      voucher: voucher,
      proofs: proofs,
      reference: reference,
    );
    if (cents >= 0 ||
        result.remaining < 0 ||
        next.any(
          (r) => r.cents <= 0 || r.cents > -cents || r.date.isBefore(date),
        )) {
      throw const FormatException('退款金额或日期超出原交易范围');
    }
    return result;
  }

  Map<String, dynamic> toJson() => {
    'date': isoDay(date),
    'cents': cents,
    'category': category,
    'note': note,
    if (refunds.isNotEmpty) 'refunds': refunds,
    if (accountId != null) 'accountId': accountId,
    if (voucher != null) 'voucher': voucher,
    if (proofs.isNotEmpty) 'proofs': proofs,
    if (reference != null) 'reference': reference,
    'id': id,
  };
  factory Bill.fromJson(Map<String, dynamic> data) => Bill(
    DateTime.parse(data['date']),
    data['category'],
    data['cents'],
    data['note'],
    refunds: [for (final r in data['refunds'] ?? []) Refund.decode(r)],
    accountId: data['accountId'],
    voucher: data['voucher'] == null ? null : Voucher.decode(data['voucher']),
    proofs: [for (final p in data['proofs'] ?? []) StatementProof.decode(p)],
    reference: data['reference'],
    id: data['id'],
  );
}

enum FinanceKind {
  card('信用卡'),
  subscription('订阅'),
  asset('资产'),
  debt('负债');

  const FinanceKind(this.label);
  final String label;
}

class Position {
  Position(
    this.kind,
    this.name,
    this.cents,
    this.date, {
    String? id,
    this.paid = 0,
    this.period = 1,
    this.paused = false,
    int? anchor,
  }) : id = id ?? const Uuid().v4(),
       anchor = anchor ?? date.day;
  final String id, name;
  final FinanceKind kind;
  final int cents, paid, period, anchor;
  final DateTime date;
  final bool paused;
  int get outstanding => cents - paid;
  bool get active => kind == FinanceKind.card
      ? outstanding > 0
      : kind == FinanceKind.subscription && !paused;
  Position change({int? paid, bool? paused, DateTime? date, int? balance}) =>
      Position(
        kind,
        name,
        balance ?? cents,
        date ?? this.date,
        id: id,
        paid: paid ?? this.paid,
        period: period,
        paused: paused ?? this.paused,
        anchor: anchor,
      );
  Position pay(int amount) {
    if (kind != FinanceKind.card || amount <= 0 || amount > outstanding) {
      throw const FormatException('还款金额超出范围');
    }
    return change(paid: paid + amount);
  }

  Position renew() {
    if (kind != FinanceKind.subscription || paused) {
      throw const FormatException('订阅未激活');
    }
    final last = DateTime(date.year, date.month + period + 1, 0);
    return change(
      date: DateTime(
        last.year,
        last.month,
        anchor > last.day ? last.day : anchor,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'cents': cents,
    'date': isoDay(date),
    'paid': paid,
    'period': period,
    'anchor': anchor,
    'paused': paused,
  };
  factory Position.decode(Map<String, dynamic> m) {
    final p = Position(
      FinanceKind.values.byName(m['kind']),
      m['name'],
      m['cents'],
      DateTime.parse(m['date']),
      id: m['id'],
      paid: m['paid'],
      period: m['period'],
      paused: m['paused'],
      anchor: m['anchor'],
    );
    if (m['id'] == null ||
        p.id.isEmpty ||
        p.name.trim().isEmpty ||
        p.cents < 0 ||
        (p.cents == 0 && p.kind != FinanceKind.asset) ||
        p.cents > 99999999999 ||
        p.paid < 0 ||
        p.paid > p.cents ||
        p.paid != 0 && p.kind != FinanceKind.card ||
        ![1, 3, 12].contains(p.period) ||
        p.anchor < 1 ||
        p.anchor > 31 ||
        isoDay(p.date) != m['date']) {
      throw const FormatException('财务记录异常');
    }
    return p;
  }
}

class Settlement {
  Settlement(
    this.before,
    this.date,
    this.amount, {
    this.account,
    this.receipt,
    this.created = false,
    String? id,
  }) : id = id ?? const Uuid().v4();
  final String id;
  final Position before;
  final DateTime date;
  final int amount;
  final Position? account;
  final Bill? receipt;
  final bool created;
  Iterable<String> get affectedIds => [
    before.id,
    if (account != null) account!.id,
    if (receipt != null) receipt!.id,
  ];

  bool get transfer => before.kind == FinanceKind.asset;
  int get fee => transfer ? -(receipt?.cents ?? 0) : 0;
  Position get after => transfer
      ? before.change(balance: before.cents + amount, date: date)
      : before.kind == FinanceKind.card
      ? before.pay(amount)
      : before.renew();
  Position? get debited =>
      account?.change(balance: account!.cents - amount - fee, date: date);
  Map<String, dynamic> toJson() => {
    'id': id,
    'before': before,
    'date': isoDay(date),
    'amount': amount,
    'account': account,
    'receipt': receipt,
    'created': created,
  };
  factory Settlement.decode(Map<String, dynamic> data) {
    final event = Settlement(
      Position.decode(data['before']),
      DateTime.parse(data['date']),
      data['amount'],
      account: data['account'] == null
          ? null
          : Position.decode(data['account']),
      receipt: data['receipt'] == null ? null : Bill.fromJson(data['receipt']),
      created: data['created'],
      id: data['id'],
    );
    final account = event.account;
    if (data['id'] == null ||
        event.id.isEmpty ||
        (!event.transfer && !event.before.active) ||
        event.amount <= 0 ||
        event.amount > 99999999999 ||
        (!event.transfer && event.amount > event.before.outstanding) ||
        event.transfer &&
            (account == null ||
                account.id == event.before.id ||
                event.after.cents > 99999999999 ||
                event.created != (event.receipt != null) ||
                event.receipt != null &&
                    (event.fee <= 0 || event.receipt!.date != event.date)) ||
        isoDay(event.date) != data['date'] ||
        account != null &&
            (account.kind != FinanceKind.asset ||
                account.cents < event.amount + event.fee) ||
        event.before.kind == FinanceKind.card &&
            (event.receipt != null || event.created) ||
        event.before.kind == FinanceKind.subscription &&
            (event.amount != event.before.cents ||
                event.receipt?.cents != -event.amount ||
                event.receipt?.date != event.date)) {
      throw const FormatException('付款记录无效');
    }
    return event;
  }
}

enum FindingStatus { pending, confirmed, normal }

class Household {
  Household(this.members, this.budget, [this.payers = const {}]) {
    if (members.length < 2 ||
        members.length > 30 ||
        members.toSet().length != members.length ||
        members.any((n) => n.trim() != n || n.isEmpty || n.length > 40) ||
        budget < 1 ||
        budget > 99999999999 ||
        payers.values.any((n) => !members.contains(n))) {
      throw const FormatException('请填写 2 至 30 位不同成员、有效预算，并保留已付款成员');
    }
  }
  final List<String> members;
  final int budget;
  final Map<String, String> payers;
  Household assign(String id, String? payer) {
    final next = {...payers}..remove(id);
    if (payer != null) next[id] = payer;
    return Household(members, budget, next);
  }

  Map<String, dynamic> toJson() => {
    'members': members,
    'budget': budget,
    'payers': payers,
  };
  factory Household.decode(Map<String, dynamic> value) => Household(
    List<String>.from(value['members']),
    value['budget'],
    Map<String, String>.from(value['payers']),
  );

  Map<String, ({int paid, int share})> amounts(Iterable<Bill> rows) {
    final paid = {for (final n in members) n: 0};
    var total = 0;
    for (final bill in rows) {
      final payer = payers[bill.id];
      if (payer == null) continue;
      paid[payer] = paid[payer]! - bill.netCents;
      total -= bill.netCents;
    }
    return {
      for (final (i, n) in members.indexed)
        n: (
          paid: paid[n]!,
          share: total ~/ members.length + (i < total % members.length ? 1 : 0),
        ),
    };
  }
}

class Book {
  Book(
    this.items,
    this.budgets, [
    this.positions = const [],
    this.history = const [],
    this.reviews = const {},
    this.lastUsed = const {},
    this.plans = const [],
    this.contracts = const [],
    this.households = const {},
  ]);
  final Map<String, Household> households;
  final List<Contract> contracts;
  final List<MoneyPlan> plans;
  final Map<String, FindingStatus> reviews;
  final Map<String, DateTime> lastUsed;
  final List<Settlement> history;
  Book copy({
    List<Bill>? items,
    Map<String, int>? budgets,
    List<Position>? positions,
    List<Settlement>? history,
    Map<String, FindingStatus>? reviews,
    Map<String, DateTime>? lastUsed,
    List<MoneyPlan>? plans,
    List<Contract>? contracts,
    Map<String, Household>? households,
  }) => Book(
    items ?? this.items,
    budgets ?? this.budgets,
    positions ?? this.positions,
    history ?? this.history,
    reviews ?? this.reviews,
    lastUsed ?? this.lastUsed,
    plans ?? this.plans,
    contracts ?? this.contracts,
    households ?? this.households,
  );
  late final paymentsByBill = {
    for (final e in history)
      if (e.receipt != null) e.receipt!.id: e,
  };
  bool linked(String id) => paymentsByBill.containsKey(id);
  late final vouchers = {
    for (final b in items)
      if (b.voucher != null) b.voucher!.key: b,
  };
  Book attach(Bill original, Voucher? voucher) {
    if (!items.contains(original) ||
        original.cents >= 0 ||
        linked(original.id) ||
        original.refunds.isNotEmpty) {
      throw const FormatException('请先核对原支出与退款状态');
    }
    if (voucher != null) {
      final known = vouchers[voucher.key];
      if (voucher.key.isEmpty ||
          known != null && known.id != original.id ||
          plans.any((p) => p.trip?.key == voucher.key)) {
        throw const FormatException('请检查票号，同一发票只能关联一次');
      }
    }
    return copy(
      items: [
        for (final b in items) b == original ? b.withVoucher(voucher) : b,
      ],
    );
  }

  List<Bill> matches(DateTime date, int cents) => items
      .where(
        (b) =>
            b.date == date &&
            b.cents == -cents &&
            b.refunds.isEmpty &&
            b.voucher == null &&
            b.proofs.isEmpty &&
            !(households[key(b.date)]?.payers.containsKey(b.id) ?? false) &&
            !linked(b.id),
      )
      .toList();

  Book transfer(
    Position from,
    Position to,
    int amount,
    DateTime date, {
    int fee = 0,
  }) {
    if (from.id == to.id ||
        !positions.contains(from) ||
        !positions.contains(to) ||
        from.kind != FinanceKind.asset ||
        to.kind != FinanceKind.asset) {
      throw const FormatException('请选择不同的转出和转入账户');
    }
    if (amount <= 0 ||
        fee < 0 ||
        amount > from.cents ||
        fee > from.cents - amount ||
        amount > 99999999999 - to.cents) {
      throw const FormatException('请检查转账金额、手续费与可用余额');
    }
    final receipt = fee == 0
        ? null
        : Bill(date, '其他', -fee, '转账手续费 · ${from.name} → ${to.name}');
    final event = Settlement(
      to,
      date,
      amount,
      account: from,
      receipt: receipt,
      created: receipt != null,
    );
    return copy(
      positions: [
        for (final p in positions)
          p == from
              ? event.debited!
              : p == to
              ? event.after
              : p,
      ],
      items: [?receipt, ...items],
      history: [event, ...history],
    );
  }

  Book settle(
    Position target, {
    required DateTime date,
    required int amount,
    Position? account,
    Bill? receipt,
    bool separate = false,
  }) {
    if (!positions.contains(target) || !target.active) {
      throw const FormatException('记录已更新，请刷新');
    }
    if (amount <= 0 || amount > target.outstanding) {
      throw const FormatException('付款金额超出范围');
    }
    if (account != null) {
      if (!positions.contains(account) || account.kind != FinanceKind.asset) {
        throw const FormatException('付款账户不可用');
      }
      if (account.cents < amount) throw const FormatException('付款账户余额不足');
    }
    final subscription = target.kind == FinanceKind.subscription;
    if (receipt?.accountId != null && account != null) {
      throw const FormatException('流水已扣款，请选择余额已更新');
    }
    if (subscription && target.cents != amount) {
      throw const FormatException('请先修改订阅金额');
    }
    if (receipt != null &&
        (!subscription || !matches(date, amount).contains(receipt))) {
      throw const FormatException('流水已变更或已关联');
    }
    if (subscription &&
        receipt == null &&
        !separate &&
        matches(date, amount).isNotEmpty) {
      throw const FormatException('请选择已有流水或确认另记一笔');
    }
    final created = subscription && receipt == null;
    final event = Settlement(
      target,
      date,
      amount,
      account: account,
      receipt: created
          ? Bill(date, '其他', -amount, '续费 · ${target.name}')
          : receipt,
      created: created,
    );
    return copy(
      positions: [
        for (final p in positions)
          if (p == target)
            event.after
          else if (p == account)
            event.debited!
          else
            p,
      ],
      items: [if (created) event.receipt!, ...items],
      history: [event, ...history],
    );
  }

  // Check all touched records before reversing a payment, including after reload.
  Book reverse(Settlement event) {
    final index = history.indexOf(event);
    if (index < 0) throw const FormatException('付款记录已变更');
    final ids = event.affectedIds.toSet();
    if (history.take(index).any((e) => e.affectedIds.any(ids.contains))) {
      throw const FormatException('请先撤销同一账户或账单上较新的付款');
    }
    bool unchanged(Position expected) => positions.any(
      (p) => p.id == expected.id && jsonEncode(p) == jsonEncode(expected),
    );
    if (!unchanged(event.after) ||
        event.account != null && !unchanged(event.debited!) ||
        event.receipt != null &&
            !items.any((b) => jsonEncode(b) == jsonEncode(event.receipt))) {
      throw const FormatException('关联记录已经变更，无法直接撤销');
    }
    return copy(
      positions: [
        for (final p in positions)
          if (p.id == event.before.id)
            event.before
          else if (p.id == event.account?.id)
            event.account!
          else
            p,
      ],
      items: items
          .where((b) => !event.created || b.id != event.receipt!.id)
          .toList(),
      history: [...history]..removeAt(index),
    );
  }

  Book mergeBackup(Book backup) => BackupMerge(this, backup).result;

  final List<Position> positions;
  int balance(FinanceKind kind) => positions
      .where((p) => p.kind == kind)
      .fold(0, (sum, p) => sum + p.outstanding);
  int get liabilities => balance(FinanceKind.debt) + balance(FinanceKind.card);
  int get netWorth => balance(FinanceKind.asset) - liabilities;
  Book replacePosition(Position record, {bool remove = false}) => copy(
    positions: [
      if (!remove) record,
      ...positions.where((p) => p.id != record.id),
    ],
    lastUsed: remove ? ({...lastUsed}..remove(record.id)) : lastUsed,
  );
  List<Position> due(DateTime now) =>
      positions
          .where(
            (p) =>
                p.active &&
                p.date.isBefore(DateTime(now.year, now.month, now.day + 8)),
          )
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
  final List<Bill> items;
  final Map<String, int> budgets;
  static String key(DateTime date) => isoDay(date).substring(0, 7);
  List<Bill> month(DateTime date) =>
      items.where((b) => key(b.date) == key(date)).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
  Map<String, dynamic> toJson() => {
    'items': items,
    'budgets': budgets,
    'positions': positions,
    'history': history,
    if (plans.isNotEmpty) 'plans': plans,
    if (contracts.isNotEmpty) 'contracts': contracts,
    if (households.isNotEmpty) 'households': households,
    if (reviews.isNotEmpty)
      'reviews': reviews.map((k, v) => MapEntry(k, v.name)),
    if (lastUsed.isNotEmpty)
      'lastUsed': lastUsed.map((k, v) => MapEntry(k, isoDay(v))),
  };
  factory Book.decode(String value) {
    final data = jsonDecode(value);
    final ids = <String>{};
    final items = <Bill>[];
    final invoiceNumbers = <String>{};
    for (final raw in data['items']) {
      final b = Bill.fromJson(raw);
      if (b.voucher != null &&
          (b.cents >= 0 ||
              b.refunds.isNotEmpty ||
              !invoiceNumbers.add(b.voucher!.key))) {
        throw const FormatException('发票重复或方向错误');
      }
      if (b.refunds.isNotEmpty) b.withRefunds(b.refunds);
      if (b.proofs.any((p) => !ids.add(p.id))) {
        throw const FormatException('对账凭据重复');
      }
      if (raw['id'] == null ||
          b.id.isEmpty ||
          !ids.add(b.id) ||
          isoDay(b.date) != raw['date'] ||
          b.cents == 0 ||
          b.cents.abs() > 99999999999 ||
          !(b.cents > 0 ? income : expense).contains(b.category)) {
        throw const FormatException('账目异常');
      }
      items.add(b);
    }
    final limits = Map<String, int>.from(data['budgets']);
    for (final pair in limits.entries) {
      if (!RegExp(r'^\d{4}-(0[1-9]|1[012])$').hasMatch(pair.key) ||
          pair.value < 1 ||
          pair.value > 99999999999) {
        throw const FormatException('预算异常');
      }
    }
    final positions = <Position>[];
    for (final value in data['positions'] ?? []) {
      final p = Position.decode(value);
      if (!ids.add(p.id)) throw const FormatException('记录编号重复');
      positions.add(p);
    }
    final history = <Settlement>[];
    final bills = {for (final b in items) b.id: b};
    final linked = <String>{};
    final kinds = {for (final p in positions) p.id: p.kind};
    if (items.any(
      (b) => b.accountId != null && kinds[b.accountId] != FinanceKind.asset,
    )) {
      throw const FormatException('流水账户不存在');
    }
    for (final value in data['history'] ?? []) {
      final e = Settlement.decode(value);
      if (!ids.add(e.id)) throw const FormatException('付款编号重复');
      final receipt = e.receipt;
      if (receipt != null &&
          (value['receipt']['id'] == null ||
              receipt.voucher != null ||
              receipt.proofs.isNotEmpty ||
              !linked.add(receipt.id) ||
              jsonEncode(bills[receipt.id]) != jsonEncode(receipt))) {
        throw const FormatException('续费支出缺失、重复或已变更');
      }
      // Deleted positions may survive only as payment snapshots.
      for (final p in [e.before, ?e.account]) {
        if (kinds.putIfAbsent(p.id, () => p.kind) != p.kind) {
          throw const FormatException('付款关联的账户类型不一致');
        }
      }
      history.add(e);
    }
    if (kinds.keys.any((id) => bills.containsKey(id)) ||
        history.any((e) => kinds.containsKey(e.id))) {
      throw const FormatException('付款关联的记录编号重复');
    }
    final reviews = Map<String, String>.from(data['reviews'] ?? {})
        .map((k, v) => MapEntry(k, FindingStatus.values.byName(v)));
    final usage = Map<String, String>.from(data['lastUsed'] ?? {}).map((k, v) {
      final date = DateTime.parse(v);
      if (isoDay(date) != v ||
          !positions.any(
            (p) => p.id == k && p.kind == FinanceKind.subscription,
          )) {
        throw const FormatException('订阅使用记录异常');
      }
      return MapEntry(k, date);
    });
    final plans = [
      for (final entry in data['plans'] ?? []) MoneyPlan.decode(entry),
    ];
    if (plans.any((p) => !ids.add(p.id))) {
      throw const FormatException('目标或多币种流水编号重复');
    }
    validateTrips(plans, invoiceNumbers);
    final contracts = [
      for (final entry in data['contracts'] ?? []) Contract.decode(entry),
    ];
    if (contracts.any((p) => !ids.add(p.id))) {
      throw const FormatException('持仓或贷款编号重复');
    }
    final households = Map<String, dynamic>.from(data['households'] ?? {})
        .map((month, value) {
          final family = Household.decode(value);
          if (!RegExp(r'^\d{4}-(0[1-9]|1[012])$').hasMatch(month) ||
              family.payers.keys.any((id) {
                final b = bills[id];
                return b == null ||
                    b.cents >= 0 ||
                    key(b.date) != month ||
                    linked.contains(id);
              })) {
            throw const FormatException('家庭支出关联错误');
          }
          return MapEntry(month, family);
        });
    return Book(
      items,
      limits,
      positions,
      history,
      reviews,
      usage,
      plans,
      contracts,
      households,
    );
  }
  Book refund(Bill original, List<Refund> next) {
    if (original.voucher != null) throw const FormatException('请先在报销台账解除发票关联');
    if (!items.contains(original) || linked(original.id)) {
      throw const FormatException('原交易已变更或关联付款');
    }
    final updated = original.withRefunds(next);
    return copy(
      items: [for (final b in items) b == original ? updated : b],
      positions: adjust(original, updated),
    );
  }

  List<Position> adjust(Bill? old, Bill? next) {
    final delta = <String, int>{};
    for (final (bill, sign) in [(old, -1), (next, 1)]) {
      final id = bill?.accountId;
      if (id != null) delta[id] = (delta[id] ?? 0) + sign * bill!.netCents;
    }
    if (delta.isEmpty) return positions;
    final updated = <Position>[];
    for (final p in positions) {
      final change = delta.remove(p.id);
      if (change == null || change == 0) {
        updated.add(p);
        continue;
      }
      final balance = p.cents + change;
      if (p.kind != FinanceKind.asset || balance < 0 || balance > 99999999999) {
        throw FormatException('${p.name} 余额不足或超限');
      }
      updated.add(p.change(balance: balance));
    }
    if (delta.isNotEmpty) throw const FormatException('账户已不存在');
    return updated;
  }

  Book put(Bill b) => _update(b, remove: false);
  Book remove(Bill b) => _update(b, remove: true);
  Book _update(Bill b, {required bool remove}) {
    if (households.values.any((f) => f.payers.containsKey(b.id))) {
      throw const FormatException('请先在家庭预算取消分摊');
    }
    if (items.any((old) => old.id == b.id && old.proofs.isNotEmpty)) {
      throw const FormatException('请先解除流水关联');
    }
    if (items.any((old) => old.id == b.id && old.voucher != null)) {
      throw const FormatException('请先解除发票关联');
    }
    if (items.any((e) => e.id == b.id && e.refunds.isNotEmpty)) {
      throw const FormatException('请先撤销关联退款');
    }
    if (linked(b.id)) throw const FormatException('请先在付款历史撤销关联续费');
    return copy(
      positions: adjust(
        items.where((old) => old.id == b.id).firstOrNull,
        remove ? null : b,
      ),
      items: [if (!remove) b, ...items.where((old) => old.id != b.id)],
    );
  }
}

class BackupMerge {
  BackupMerge(Book local, Book backup) {
    Map<String, Object> index(Book book) => {
      for (final p in book.plans) p.id: p,
      for (final p in book.contracts) p.id: p,
      for (final p in book.positions) p.id: p,
      for (final b in book.items) b.id: b,
      for (final e in book.history) e.id: e,
    };
    final existing = index(local), incoming = index(backup);
    final proofs = {
      for (final b in local.items)
        for (final p in b.proofs) p.id: b.id,
    };
    final refs = {
      for (final b in local.items) ...{
        if (b.reference != null) b.reference!: b.id,
        for (final p in b.proofs)
          if (p.reference != null) p.reference!: b.id,
      },
    };
    final edges = <String, List<String>>{};
    final blocked = <String>{};
    final reserved = local.history.expand((e) => e.affectedIds).toSet();
    final receipts = {
      for (final p in local.plans)
        if (p.trip != null && p.trip!.key.isNotEmpty) p.trip!.key: p.id,
      for (final b in local.items)
        if (b.voucher != null) b.voucher!.key: b.id,
    };
    for (final p in backup.plans) {
      final link = p.trip;
      if (link == null) continue;
      (edges[link.id] ??= []).add(p.id);
      if (receipts[link.key] != null && receipts[link.key] != p.id) {
        blocked.add(p.id);
        conflicts.add('旅行凭证 ${link.receipt} · 已有关联支出');
      }
    }
    for (final id in incoming.keys.where(proofs.containsKey)) {
      blocked.add(id);
      conflicts.add('流水 $id · 本机已关联其他交易');
    }
    for (final b in backup.items) {
      final shared = [
        b.reference,
        ...b.proofs.map((p) => p.reference),
      ].any((r) => refs.containsKey(r) && refs[r] != b.id);
      if (shared ||
          b.proofs.any(
            (p) =>
                existing.containsKey(p.id) ||
                proofs.containsKey(p.id) && proofs[p.id] != b.id,
          )) {
        blocked.add(b.id);
        conflicts.add('${isoDay(b.date)} · 已有相同流水凭据');
      }
      final owner = receipts[b.voucher?.key];
      if (owner != null && owner != b.id) {
        blocked.add(b.id);
        conflicts.add('发票 ${b.voucher!.number} · 已关联其他支出');
      }
      final id = b.accountId;
      if (id == null) continue;
      (edges[id] ??= []).add(b.id);
      (edges[b.id] ??= []).add(id);
    }
    for (final e in backup.history) {
      for (final id in e.affectedIds) {
        (edges[e.id] ??= []).add(id);
        (edges[id] ??= []).add(e.id);
        if (!incoming.containsKey(id) && existing.containsKey(id)) {
          blocked.add(id);
          conflicts.add('${e.before.name} · 备份已删除关联账户或账单');
        }
      }
      final linked = local.paymentsByBill[e.receipt?.id];
      if (linked != null && linked.id != e.id) {
        blocked.add(e.id);
        conflicts.add('${e.before.name} · 支出已关联其他续费');
      }
    }
    for (final entry in incoming.entries) {
      final id = entry.key, old = existing[id];
      if (old == null && !reserved.contains(id)) continue;
      if (jsonEncode(old) == jsonEncode(entry.value)) {
        identical++;
        continue;
      }
      blocked.add(id);
      final label = switch (entry.value) {
        Bill b => '${isoDay(b.date)} ${b.category} ¥${yuan(b.cents)}',
        Position p => '${p.kind.label} · ${p.name}',
        Settlement e => '付款 · ${e.before.name}',
        MoneyPlan p => '${p.type.label} · ${p.name}',
        Contract p => '${p.kind.label} · ${p.name}',
        _ => id,
      };
      conflicts.add('$label · ${old == null ? '本机已删除' : '同编号内容不同'}');
    }
    // A conflicting balance must also exclude dependent payments and receipts.
    final pending = blocked.toList();
    while (pending.isNotEmpty) {
      for (final id in edges[pending.removeLast()] ?? const <String>[]) {
        if (blocked.add(id)) pending.add(id);
      }
    }
    bool accept(String id) =>
        !existing.containsKey(id) && !blocked.contains(id);
    final limits = {...local.budgets};
    for (final pair in backup.budgets.entries) {
      if (!limits.containsKey(pair.key)) {
        limits[pair.key] = pair.value;
      } else if (limits[pair.key] == pair.value) {
        identical++;
      } else {
        conflicts.add('${pair.key} · 月预算不同');
      }
    }
    final rows = backup.items.where((b) => accept(b.id)).toList();
    final positions = backup.positions.where((p) => accept(p.id)).toList();
    final payments = backup.history.where((e) => accept(e.id)).toList();
    final plans = backup.plans.where((p) => accept(p.id)).toList();
    planCount = plans.length;
    final contracts = backup.contracts.where((c) => accept(c.id)).toList();
    contractCount = contracts.length;
    Map<String, T> combine<T>(
      Map<String, T> local,
      Map<String, T> backup,
      String label, {
      Set<String>? exclude,
    }) {
      final values = {...local};
      for (final entry in backup.entries) {
        if (exclude?.contains(entry.key) == true) continue;
        if (!values.containsKey(entry.key)) {
          values[entry.key] = entry.value;
          annotations++;
        } else if (values[entry.key] == entry.value ||
            entry.value is Household &&
                jsonEncode(values[entry.key]) == jsonEncode(entry.value)) {
          identical++;
        } else {
          conflicts.add('$label · 本机与备份记录不同');
        }
      }
      return values;
    }

    result = Book(
      [...rows, ...local.items],
      limits,
      [...local.positions, ...positions],
      [...local.history, ...payments],
      combine(local.reviews, backup.reviews, '异常判断'),
      combine(local.lastUsed, backup.lastUsed, '订阅使用日期', exclude: blocked),
      [...local.plans, ...plans],
      [...local.contracts, ...contracts],
      combine(
        local.households,
        backup.households,
        '家庭预算',
        exclude: {
          for (final e in backup.households.entries)
            if (e.value.payers.keys.any(
              (id) => blocked.contains(id) || local.linked(id),
            ))
              e.key,
        },
      ),
    );
    bills = rows.length;
    holdings = positions.length;
    history = payments.length;
    budgets = limits.length - local.budgets.length;
    skipped =
        incoming.length +
        backup.budgets.length +
        backup.reviews.length +
        backup.lastUsed.length +
        backup.households.length -
        identical -
        added;
  }
  final conflicts = <String>[];
  int identical = 0;
  late final Book result;
  late final int bills, holdings, history, budgets, skipped;
  int annotations = 0;
  late final int planCount;
  late final int contractCount;
  int get added =>
      bills +
      holdings +
      history +
      budgets +
      annotations +
      planCount +
      contractCount;
}

List<String> monthlyReport(Book book, DateTime month, DateTime today) {
  final current = Book.key(month) == Book.key(today);
  final previous = DateTime(month.year, month.month - 1);
  final cutoff = current ? today.day : 31;
  final rows = book.month(month).where((b) => b.date.day <= cutoff);
  if (rows.isEmpty) return ['本期暂无记录'];
  final last = book.month(previous).where((b) => b.date.day <= cutoff);
  final a = Totals(rows), b = Totals(last);
  final changes = [
    for (final category in a.categories.keys)
      (category, a.categories[category]! - (b.categories[category] ?? 0)),
  ]..sort((x, y) => y.$2.compareTo(x.$2));
  final large = rows.where((b) => b.netCents < 0).toList()
    ..sort((x, y) => x.netCents.compareTo(y.netCents));
  final delta = a.spent - b.spent;
  final budget = book.budgets[Book.key(month)];
  final days = DateTime(today.year, today.month + 1, 0).day - today.day + 1;
  return [
    if (current) '截至 ${today.month} 月 ${today.day} 日',
    if (last.isEmpty)
      '上月同期暂无记录'
    else
      '较上月${current ? '同期' : ''}${delta == 0
          ? '支出持平'
          : delta > 0
          ? '多支出 ¥${yuan(delta)}'
          : '少支出 ¥${yuan(-delta)}'}',
    if (last.isNotEmpty && changes.isNotEmpty && changes.first.$2 > 0)
      '增支最多 · ${changes.first.$1} +¥${yuan(changes.first.$2)}',
    if (large.isNotEmpty)
      '最大支出 · ${large.first.date.day} 日 ${large.first.category} ¥${yuan(-large.first.netCents)}',
    if (current && budget != null && budget > a.spent)
      '含今天剩余 $days 天 · 日均可用 ¥${yuan((budget - a.spent) ~/ days)}',
  ];
}

class Totals {
  Totals(Iterable<Bill> bills) {
    for (final b in bills) {
      if (b.cents > 0) {
        received += b.cents;
      } else if (b.netCents < 0) {
        spent -= b.netCents;
        categories.update(
          b.category,
          (n) => n - b.netCents,
          ifAbsent: () => -b.netCents,
        );
      }
    }
  }
  int spent = 0, received = 0;
  int get net => received - spent;
  final categories = <String, int>{};
}
