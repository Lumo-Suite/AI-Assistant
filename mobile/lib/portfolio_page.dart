import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'money_plan.dart';
import 'planner.dart';
import 'portfolio.dart';

class PortfolioPage extends StatefulWidget {
  const PortfolioPage({super.key, required this.data, required this.save});
  final List<Contract> data;
  final Future<bool> Function(List<Contract>) save;
  @override
  State<PortfolioPage> createState() => _PortfolioPageState();
}

class _PortfolioPageState extends State<PortfolioPage> {
  late List<Contract> data = widget.data;
  bool loans = false, busy = false;
  Future<void> persist(Contract? old, Contract? next) async {
    if (busy) return;
    final updated = [?next, ...data.where((p) => p.id != old?.id)];
    setState(() => busy = true);
    try {
      if (await widget.save(updated) && mounted) setState(() => data = updated);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(Contract item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除${item.name}？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await persist(item, null);
  }

  Future<void> edit([Contract? old]) async {
    final h = old is Holding ? old : null, l = old is Loan ? old : null;
    var name = old?.name ?? '',
        kind = old?.kind ?? (loans ? Product.mortgage : Product.equity);
    var date = old?.date ?? DateTime.now();
    var cost = h == null ? '' : yuan(h.cost),
        price = h == null ? '' : decimal(h.price),
        quantity = h == null ? '' : decimal(h.quantity),
        source = h?.source ?? '';
    var principal = l == null ? '' : yuan(l.principal),
        months = l?.months.toString() ?? '',
        annual = l == null ? '' : yuan(l.annual);
    var extra = l == null || l.extra == 0 ? '' : yuan(l.extra),
        when = l == null || l.extra == 0 ? '' : l.when.toString();
    String? error;
    Widget field(
      String label,
      String initial,
      ValueChanged<String> change, {
      bool text = false,
    }) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextFormField(
        initialValue: initial,
        onChanged: change,
        maxLength: text ? 100 : null,
        keyboardType: text
            ? TextInputType.text
            : const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, counterText: ''),
      ),
    );
    final next = await showModalBottomSheet<Contract>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              18,
              0,
              18,
              MediaQuery.viewInsetsOf(ctx).bottom + 18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<Product>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: '类型'),
                  items: [
                    for (final k in Product.values)
                      if (k.loan == loans)
                        DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                  onChanged: (v) => refresh(() => kind = v!),
                ),
                field('名称', name, (s) => name = s, text: true),
                if (loans) ...[
                  field('本金（元）', principal, (s) => principal = s),
                  field('年利率（%）', annual, (s) => annual = s),
                  field('还款月数', months, (s) => months = s),
                  field('提前还款期次（选填）', when, (s) => when = s),
                  field('额外偿还本金（元）', extra, (s) => extra = s),
                ] else ...[
                  field('持有数量', quantity, (s) => quantity = s),
                  field('总成本（元）', cost, (s) => cost = s),
                  field('最新单价（元）', price, (s) => price = s),
                  field('报价来源', source, (s) => source = s, text: true),
                ],
                TextButton.icon(
                  icon: const Icon(LucideIcons.calendarDays),
                  label: Text('${loans ? "首期还款" : "报价日期"} · ${isoDay(date)}'),
                  onPressed: () async {
                    final d = await chooseDay(ctx, date);
                    if (d != null && ctx.mounted) {
                      refresh(
                        () => date = DateTime(
                          d.year,
                          d.month,
                          d.day,
                          date.hour,
                          date.minute,
                        ),
                      );
                    }
                  },
                ),
                if (!loans)
                  TextButton.icon(
                    icon: const Icon(LucideIcons.clock),
                    label: Text(TimeOfDay.fromDateTime(date).format(ctx)),
                    onPressed: () async {
                      final t = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay.fromDateTime(date),
                      );
                      if (t != null && ctx.mounted) {
                        refresh(
                          () => date = DateTime(
                            date.year,
                            date.month,
                            date.day,
                            t.hour,
                            t.minute,
                          ),
                        );
                      }
                    },
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                FilledButton.icon(
                  icon: const Icon(LucideIcons.check),
                  label: const Text('保存'),
                  onPressed: () {
                    try {
                      final zero = RegExp(r'^0(?:\.0+)?$');
                      final Contract result = loans
                          ? Loan(
                              id: l?.id,
                              kind: kind,
                              name: name.trim(),
                              date: DateUtils.dateOnly(date),
                              principal: parseCents(principal),
                              annual: zero.hasMatch(annual.trim())
                                  ? 0
                                  : parseCents(annual),
                              months: int.tryParse(months) ?? 0,
                              extra: extra.trim().isEmpty
                                  ? 0
                                  : parseCents(extra),
                              when: when.trim().isEmpty
                                  ? 0
                                  : int.tryParse(when) ?? -1,
                            )
                          : Holding(
                              id: h?.id,
                              kind: kind,
                              name: name.trim(),
                              date: date,
                              quantity: millionths(quantity),
                              cost: parseCents(cost),
                              price: zero.hasMatch(price.trim())
                                  ? 0
                                  : millionths(price),
                              source: source.trim(),
                            );
                      Navigator.pop(ctx, result);
                    } on FormatException catch (e) {
                      refresh(() => error = e.message);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (next != null && mounted) await persist(old, next);
  }

  @override
  Widget build(BuildContext context) {
    final rows = data.where((p) => p.kind.loan == loans).toList();
    final holdings = rows.whereType<Holding>();
    final value = holdings.fold<int>(0, (n, h) => n + h.value);
    final gain = holdings.fold<int>(0, (n, h) => n + h.gain);
    return Scaffold(
      appBar: AppBar(
        title: const Text('持仓与贷款'),
        actions: [
          IconButton(
            tooltip: loans ? '新建贷款' : '添加持仓',
            onPressed: busy ? null : () => edit(),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('投资持仓')),
                    ButtonSegment(value: true, label: Text('贷款试算')),
                  ],
                  selected: {loans},
                  showSelectedIcon: false,
                  onSelectionChanged: busy
                      ? null
                      : (s) => setState(() => loans = s.single),
                ),
                if (busy) const LinearProgressIndicator(),
                const SizedBox(height: 14),
                if (rows.isEmpty)
                  Text(loans ? '暂无贷款' : '暂无持仓', textAlign: TextAlign.center)
                else if (!loans)
                  Text(
                    '市值 ¥${yuan(value)} · 浮动盈亏 ¥${yuan(gain)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                for (final c in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${c.kind.label} · ${c.name}'),
                    onTap: busy ? null : () => edit(c),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (c is Holding) ...[
                          Text(
                            '${decimal(c.quantity)} × ¥${decimal(c.price)} · 市值 ¥${yuan(c.value)}',
                          ),
                          Text('成本 ¥${yuan(c.cost)} · 盈亏 ¥${yuan(c.gain)}'),
                          Text(
                            '${c.source} · ${isoDay(c.date)} ${TimeOfDay.fromDateTime(c.date).format(context)}',
                          ),
                        ] else if (c is Loan) ...[
                          Text(
                            '等额本息 · 月供 ¥${yuan(c.payment)} · 利息 ¥${yuan(c.interest)}',
                          ),
                          Text(
                            '年利率 ${yuan(c.annual)}% · ${c.schedule.length} 期',
                          ),
                          if (c.extra > 0)
                            Text(
                              '少付利息 ¥${yuan(c.saved)} · 缩短 ${c.months - c.schedule.length} 期',
                            ),
                          TextButton.icon(
                            icon: const Icon(LucideIcons.table),
                            label: const Text('摊还表'),
                            onPressed: () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _Schedule(loan: c),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    trailing: IconButton(
                      tooltip: '删除',
                      icon: const Icon(LucideIcons.trash2),
                      onPressed: busy ? null : () => remove(c),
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

class _Schedule extends StatelessWidget {
  const _Schedule({required this.loan});
  final Loan loan;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(loan.name)),
    body: SafeArea(
      child: ListView.builder(
        itemCount: loan.schedule.length,
        itemBuilder: (_, i) {
          final row = loan.schedule[i];
          return ListTile(
            title: Text('第 ${i + 1} 期 · ${isoDay(row.date)}'),
            subtitle: Text(
              '本金 ¥${yuan(row.principal)} · 利息 ¥${yuan(row.interest)}\n${row.extra > 0 ? "额外还款 ¥${yuan(row.extra)} · " : ""}剩余 ¥${yuan(row.balance)}',
            ),
          );
        },
      ),
    ),
  );
}
