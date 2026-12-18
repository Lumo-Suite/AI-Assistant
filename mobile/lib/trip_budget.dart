import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'money_plan.dart';
import 'itinerary.dart';
import 'memory_store.dart';

bool get canReadTrips =>
    !kIsWeb &&
    [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ].contains(defaultTargetPlatform);

Future<List<Reservation>> travelRows(MemoryStore? store) async {
  final records =
      await (store ?? DeviceMemoryStore(name: 'assistant.itinerary.v1')).read();
  return records.map(Reservation.decode).toList();
}

class TripEstimate {
  const TripEstimate(this.fare, this.room, this.daily);
  final int fare, room, daily;
  int cost(int people, int days) {
    if (people < 1 ||
        people > 100 ||
        days < 1 ||
        days > 365 ||
        [fare, room, daily].any((n) => n < 0 || n > 10000000)) {
      throw const FormatException('请核对人数、天数和单价');
    }
    return fare * people +
        room * ((people + 1) ~/ 2) * (days - 1) +
        daily * people * days;
  }
}

class TripBudget {
  TripBudget(this.target, Iterable<MoneyPlan> all)
    : rows = all.where((p) => p.trip?.id == target.id).toList()
        ..sort((a, b) => a.date.compareTo(b.date)) {
    if (target.type != PlanType.trip || target.currency != Currency.cny) {
      throw const FormatException('请使用人民币旅行目标');
    }
  }
  final MoneyPlan target;
  final List<MoneyPlan> rows;
  late final totals = ExchangeTotals(rows);
  int? get remaining => totals.missing > 0 ? null : target.amount + totals.net;
  int? claimed(TripClaim state) {
    final t = ExchangeTotals(rows.where((p) => p.trip!.claim == state));
    return t.missing > 0 ? null : -t.net;
  }

  String csv() {
    String safe(String value) {
      final s = value.replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
      return RegExp(r'^[=+@-]').hasMatch(s) ? "'$s" : s;
    }

    return '\ufeff${const ListToCsvConverter().convert([
      ['旅行', '日期', '商户', '订单号', '原币', '金额', '汇率', '来源', '人民币', '报销凭证号', '状态'],
      for (final p in rows) [safe(target.name), isoDay(p.date), safe(p.name), safe(p.trip!.order), p.currency.code, p.currency.scale == 1 ? p.amount.toString() : yuan(p.amount), p.rate == null ? '' : decimal(p.rate!), safe(p.source), p.cny == null ? '待补汇率' : yuan(-p.cny!), safe(p.trip!.receipt), p.trip!.claim.label],
    ])}';
  }
}

class TripBudgetPage extends StatefulWidget {
  const TripBudgetPage({super.key, required this.budget, this.orders});
  final MemoryStore? orders;
  final TripBudget budget;
  @override
  State<TripBudgetPage> createState() => _TripBudgetPageState();
}

class _TripBudgetPageState extends State<TripBudgetPage> {
  Map<String, Leg>? linked;
  @override
  void initState() {
    super.initState();
    if (widget.budget.rows.any((p) => p.trip!.legId != null)) readOrders();
  }

  Future<void> readOrders() async {
    try {
      final rows = await travelRows(widget.orders);
      if (mounted) {
        setState(
          () => linked = {for (final row in rows) row.record.id: row.current},
        );
      }
    } catch (_) {
      if (mounted) setState(() => linked = {});
    }
  }

  String legSummary(TripLink link) {
    if (linked == null) return '正在核对行程';
    final leg = linked![link.legId];
    if (leg == null || leg['订单号'] != link.order) return '原行程不可用';
    return '${leg['名称']} · ${leg.state.label}\n${leg.route} · ${leg['开始']}';
  }

  int people = 2, days = 5;
  final costs = [
    ['1800', '700', '300'],
    ['2500', '1200', '450'],
  ];
  bool saving = false;
  Future<void> export() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出旅行明细？'),
        content: const Text('未加密的 CSV 包含订单和报销凭证号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导出'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => saving = true);
    try {
      await FilePicker.saveFile(
        fileName: 'trip-${isoDay(widget.budget.target.date)}.csv',
        bytes: utf8.encode(widget.budget.csv()),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导出失败，请检查保存位置')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget counter(String name, int value, int max, ValueChanged<int> update) =>
      Row(
        children: [
          Expanded(child: Text('$name · $value')),
          IconButton(
            tooltip: '减少$name',
            icon: const Icon(LucideIcons.minus),
            onPressed: value <= 1
                ? null
                : () => setState(() => update(value - 1)),
          ),
          IconButton(
            tooltip: '增加$name',
            icon: const Icon(LucideIcons.plus),
            onPressed: value >= max
                ? null
                : () => setState(() => update(value + 1)),
          ),
        ],
      );
  Widget option(int i) {
    final values = costs[i];
    int? price;
    try {
      int parse(String s) =>
          RegExp(r'^0(\.00?)?$').hasMatch(s) ? 0 : Currency.cny.parse(s);
      price = TripEstimate(
        parse(values[0]),
        parse(values[1]),
        parse(values[2]),
      ).cost(people, days);
    } on FormatException {
      price = null;
    }
    final delta = price == null ? null : widget.budget.target.amount - price;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '方案 ${i == 0 ? "A" : "B"} · ${price == null ? "请检查金额" : "¥${yuan(price)}"}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (delta != null)
          Text('${delta < 0 ? "超出" : "余量"} ¥${yuan(delta.abs())}'),
        for (final (j, label) in ['往返交通 / 人', '双人房 / 间夜', '日常开支 / 人天'].indexed)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: TextFormField(
              initialValue: values[j],
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: label, prefixText: '¥ '),
              onChanged: (s) => setState(() => values[j] = s.trim()),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.budget;
    String money(int? n) => n == null ? '待补汇率' : '¥${yuan(n)}';
    return Scaffold(
      appBar: AppBar(
        title: Text(b.target.name),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.download),
            tooltip: '导出旅行明细',
            onPressed: b.rows.isEmpty || saving ? null : export,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
              children: [
                Text('总预算 · ${money(b.target.amount)}'),
                Text(
                  '预算余额 · ${money(b.remaining)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (b.totals.missing > 0) Text('${b.totals.missing} 笔缺少汇率'),
                Wrap(
                  spacing: 16,
                  children: [
                    for (final e in b.totals.original.entries)
                      Text(e.key.format(-e.value)),
                  ],
                ),
                const Divider(height: 24),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('方案比较 · 单价估算'),
                  children: [
                    counter('人数', people, 100, (v) => people = v),
                    counter('天数', days, 365, (v) => days = v),
                    option(0),
                    option(1),
                  ],
                ),
                const SizedBox(height: 16),
                Text('支出与报销', style: Theme.of(context).textTheme.titleMedium),
                for (final s in TripClaim.values)
                  if (b.rows.any((p) => p.trip!.claim == s))
                    Text('${s.label} · ${money(b.claimed(s))}'),
                if (b.rows.isEmpty) const Text('暂无关联支出'),
                for (final p in b.rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${p.name} · ${p.currency.format(p.amount)}'),
                    subtitle: Text(
                      [
                        '${isoDay(p.date)} · ${p.trip!.claim.label}',
                        if (p.trip!.order.isNotEmpty) '订单 · ${p.trip!.order}',
                        if (p.trip!.legId != null) legSummary(p.trip!),
                        if (p.trip!.receipt.isNotEmpty)
                          '凭证 · ${p.trip!.receipt}',
                        if (p.currency != Currency.cny)
                          p.cny == null
                              ? '待补汇率'
                              : '${p.source} · ${decimal(p.rate!)} · ${money(-p.cny!)}',
                      ].join('\n'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
