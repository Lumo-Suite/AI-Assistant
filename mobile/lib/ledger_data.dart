import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'actions.dart';

const expense = ['餐饮', '交通', '居住', '购物', '旅行', '健康', '教育', '其他'];
const income = ['工资', '奖金', '兼职', '其他收入'];

class Bill {
  Bill(this.date, this.category, this.cents, this.note, {String? id})
    : id = id ?? const Uuid().v4();
  final DateTime date;
  final int cents;
  final String category, note, id;
  Map<String, dynamic> toJson() => {
    'date': isoDay(date),
    'cents': cents,
    'category': category,
    'note': note,
    'id': id,
  };
  factory Bill.fromJson(Map<String, dynamic> data) => Bill(
    DateTime.parse(data['date']),
    data['category'],
    data['cents'],
    data['note'],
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

  Position get after =>
      before.kind == FinanceKind.card ? before.pay(amount) : before.renew();
  Position? get debited =>
      account?.change(balance: account!.cents - amount, date: date);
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
        !event.before.active ||
        event.amount <= 0 ||
        event.amount > event.before.outstanding ||
        isoDay(event.date) != data['date'] ||
        account != null &&
            (account.kind != FinanceKind.asset ||
                account.cents < event.amount) ||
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

class Book {
  Book(
    this.items,
    this.budgets, [
    this.positions = const [],
    this.history = const [],
  ]);
  final List<Settlement> history;
  Book copy({
    List<Bill>? items,
    Map<String, int>? budgets,
    List<Position>? positions,
    List<Settlement>? history,
  }) => Book(
    items ?? this.items,
    budgets ?? this.budgets,
    positions ?? this.positions,
    history ?? this.history,
  );
  late final paymentsByBill = {
    for (final e in history)
      if (e.receipt != null) e.receipt!.id: e,
  };
  bool linked(String id) => paymentsByBill.containsKey(id);
  List<Bill> matches(DateTime date, int cents) => items
      .where((b) => b.date == date && b.cents == -cents && !linked(b.id))
      .toList();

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
  Book replacePosition(Position record, {bool remove = false}) => Book(
    items,
    budgets,
    [if (!remove) record, ...positions.where((p) => p.id != record.id)],
    history,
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
  };
  factory Book.decode(String value) {
    final data = jsonDecode(value);
    final ids = <String>{};
    final items = <Bill>[];
    for (final raw in data['items']) {
      final b = Bill.fromJson(raw);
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
    for (final value in data['history'] ?? []) {
      final e = Settlement.decode(value);
      if (!ids.add(e.id)) throw const FormatException('付款编号重复');
      final receipt = e.receipt;
      if (receipt != null &&
          (value['receipt']['id'] == null ||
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
    return Book(items, limits, positions, history);
  }
  Book put(Bill b) => _update(b, remove: false);
  Book remove(Bill b) => _update(b, remove: true);
  Book _update(Bill b, {required bool remove}) {
    if (linked(b.id)) throw const FormatException('请先在付款历史撤销关联续费');
    return copy(
      items: [if (!remove) b, ...items.where((old) => old.id != b.id)],
    );
  }
}

class BackupMerge {
  BackupMerge(Book local, Book backup) {
    Map<String, Object> index(Book book) => {
      for (final p in book.positions) p.id: p,
      for (final b in book.items) b.id: b,
      for (final e in book.history) e.id: e,
    };
    final existing = index(local), incoming = index(backup);
    final edges = <String, List<String>>{};
    final blocked = <String>{};
    final reserved = local.history.expand((e) => e.affectedIds).toSet();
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
    result = Book(
      [...rows, ...local.items],
      limits,
      [...local.positions, ...positions],
      [...local.history, ...payments],
    );
    bills = rows.length;
    holdings = positions.length;
    history = payments.length;
    budgets = limits.length - local.budgets.length;
    skipped = incoming.length + backup.budgets.length - identical - added;
  }
  final conflicts = <String>[];
  int identical = 0;
  late final Book result;
  late final int bills, holdings, history, budgets, skipped;
  int get added => bills + holdings + history + budgets;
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
  final large = rows.where((b) => b.cents < 0).toList()
    ..sort((x, y) => x.cents.compareTo(y.cents));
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
      '最大支出 · ${large.first.date.day} 日 ${large.first.category} ¥${yuan(-large.first.cents)}',
    if (current && budget != null && budget > a.spent)
      '含今天剩余 $days 天 · 日均可用 ¥${yuan((budget - a.spent) ~/ days)}',
  ];
}

class Totals {
  Totals(Iterable<Bill> bills) {
    for (final b in bills) {
      if (b.cents > 0) {
        received += b.cents;
      } else {
        spent -= b.cents;
        categories.update(
          b.category,
          (n) => n - b.cents,
          ifAbsent: () => -b.cents,
        );
      }
    }
  }
  int spent = 0, received = 0;
  int get net => received - spent;
  final categories = <String, int>{};
}
