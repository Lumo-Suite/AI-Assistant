import 'actions.dart';

enum ActivityKind {
  quote('报价'),
  buy('购买'),
  ship('发货'),
  transit('运输中'),
  dispatch('派送中'),
  delivered('签收'),
  returnRequest('申请退换'),
  refund('售后退款'),
  insurance('投保'),
  inspection('年检'),
  maintenance('保养'),
  parking('停车'),
  charge('充电'),
  rent('房租'),
  utilities('水电燃气'),
  water('水费'),
  electricity('电费'),
  gas('燃气费'),
  property('物业费'),
  broadband('宽带'),
  payment('付款'),
  verification('核对缴费'),
  claim('申请理赔'),
  payout('理赔回款'),
  signed('签约'),
  renewed('续签'),
  assigned('分工'),
  gift('送礼'),
  supplies('采购'),
  vaccine('疫苗'),
  deworm('驱虫'),
  checkup('体检'),
  conversation('沟通'),
  opportunity('商机'),
  proposal('方案'),
  won('成交'),
  lost('未成交'),
  match('职位匹配'),
  application('投递'),
  interview('面试'),
  offer('录用'),
  declined('未录用');

  const ActivityKind(this.label);
  final String label;
  bool get isPayment => switch (this) {
    rent ||
    utilities ||
    water ||
    electricity ||
    gas ||
    property ||
    broadband ||
    payment => true,
    _ => false,
  };
  bool get requiresAmount => switch (this) {
    quote ||
    buy ||
    refund ||
    parking ||
    charge ||
    verification ||
    payout => true,
    _ => isPayment,
  };
}

class Activity {
  Activity(this.kind, this.date, this.detail, {this.cents, this.paymentId}) {
    if (detail.trim().isEmpty ||
        detail.length > 500 ||
        paymentId != null &&
            (paymentId!.trim().isEmpty ||
                paymentId!.length > 128 ||
                !(kind.isPayment || kind == ActivityKind.verification)) ||
        kind.requiresAmount && cents == null ||
        cents != null && (cents! <= 0 || cents! > 99999999999)) {
      throw const FormatException('请核对明细和金额');
    }
  }
  final ActivityKind kind;
  final DateTime date;
  final String detail;
  final int? cents;
  final String? paymentId;
  String get label => [
    '${isoDay(date)} · ${kind.label}',
    detail,
    if (cents != null) '¥${yuan(cents!)}',
  ].join(' · ');
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'date': isoDay(date),
    'detail': detail,
    if (cents != null) 'cents': cents,
    if (paymentId != null) 'paymentId': paymentId,
  };
  factory Activity.decode(Map<String, dynamic> m) {
    final date = DateTime.parse(m['date']);
    if (isoDay(date) != m['date']) throw const FormatException('记录日期不正确');
    return Activity(
      ActivityKind.values.byName(m['kind']),
      date,
      m['detail'],
      cents: m['cents'],
      paymentId: m['paymentId'],
    );
  }
}

class History {
  History(Iterable<Activity> items) {
    final indexed = items.indexed.toList()
      ..sort((a, b) {
        final d = a.$2.date.compareTo(b.$2.date);
        return d == 0 ? a.$1.compareTo(b.$1) : d;
      });
    for (final (_, entry) in indexed) {
      final amount = entry.cents ?? 0;
      final id = entry.paymentId;
      if (entry.kind.isPayment) {
        if (id == null) {
          legacyBalance += amount;
        } else {
          if (balances.containsKey(id)) throw const FormatException('缴费记录重复');
          balances[id] = amount;
        }
        continue;
      }
      switch (entry.kind) {
        case ActivityKind.quote:
          final name = entry.detail.trim().toLowerCase();
          final prev = latest[name];
          if (prev != null && prev.cents! > amount) {
            drops[name] = prev.cents! - amount;
          } else {
            drops.remove(name);
          }
          latest[name] = entry;
        case ActivityKind.buy:
          paid += amount;
        case ActivityKind.refund:
          refunded += amount;
          if (refunded > paid) throw const FormatException('退款不能超过当时累计购买金额');
        case ActivityKind.verification:
          final before = id == null ? legacyBalance : balances[id];
          if (before == null) throw const FormatException('核对记录缺少对应的缴费或早于缴费日期');
          if (amount > before) {
            throw const FormatException('核对金额不能超过待核对余额');
          }
          if (id == null) {
            legacyBalance -= amount;
          } else {
            balances[id] = before - amount;
          }
        case ActivityKind.insurance ||
            ActivityKind.inspection ||
            ActivityKind.maintenance ||
            ActivityKind.charge ||
            ActivityKind.parking:
          if (amount > 0) {
            costs.update(entry.kind, (v) => v + amount, ifAbsent: () => amount);
          }
        default:
          break;
      }
    }
  }
  final latest = <String, Activity>{};
  final drops = <String, int>{};
  final balances = <String, int>{};
  final costs = <ActivityKind, int>{};
  int paid = 0, refunded = 0, legacyBalance = 0;
  int get outstanding =>
      balances.values.fold(legacyBalance, (sum, v) => sum + v);
  List<String> get summary {
    final quotes = latest.entries.toList()
      ..sort((a, b) => a.value.cents!.compareTo(b.value.cents!));
    return [
      for (final e in quotes)
        '${e.value.detail} · ¥${yuan(e.value.cents!)}${drops.containsKey(e.key) ? " · 降价 ¥${yuan(drops[e.key]!)}" : ""}',
      if (paid > 0) '实付 ¥${yuan(paid - refunded)} · 已退 ¥${yuan(refunded)}',
      if (outstanding > 0) '待核对 ¥${yuan(outstanding)}',
      if (legacyBalance > 0) '其中旧记录待核对 ¥${yuan(legacyBalance)}',
      for (final e in costs.entries) '${e.key.label}合计 ¥${yuan(e.value)}',
    ];
  }
}
