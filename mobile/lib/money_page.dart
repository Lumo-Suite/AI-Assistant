import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'money_plan.dart';
import 'planner.dart';
import 'trip_budget.dart';
import 'itinerary.dart';
import 'memory_store.dart';

class MoneyPage extends StatefulWidget {
  const MoneyPage({
    super.key,
    required this.data,
    required this.month,
    required this.save,
    this.orders,
  });
  final List<MoneyPlan> data;
  final MemoryStore? orders;
  final DateTime month;
  final Future<bool> Function(List<MoneyPlan>) save;
  @override
  State<MoneyPage> createState() => _MoneyPageState();
}

class _MoneyPageState extends State<MoneyPage> {
  late List<MoneyPlan> data = widget.data;
  late DateTime month = widget.month;
  bool goals = false, busy = false;
  Future<void> persist(MoneyPlan? old, MoneyPlan? next) async {
    if (busy) return;
    final updated = [?next, ...data.where((p) => p.id != old?.id)];
    setState(() => busy = true);
    try {
      validateTrips(updated, const []);
      if (await widget.save(updated) && mounted) {
        setState(() {
          data = updated;
          if (next != null && !next.type.goal) month = next.date;
        });
      }
    } on FormatException catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([MoneyPlan? old]) async {
    final now = day(DateTime.now());
    final next = await showModalBottomSheet<MoneyPlan>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlanForm(
        old: old,
        orders: widget.orders,
        trips: data
            .where((p) => p.type == PlanType.trip && p.currency == Currency.cny)
            .toList(),
        goals: goals,
        date: goals || DateUtils.isSameMonth(now, month)
            ? now
            : DateTime(month.year, month.month),
      ),
    );
    if (mounted && next != null) await persist(old, next);
  }

  Future<void> remove(MoneyPlan item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除${goals ? "目标" : "流水"}？'),
        content: Text('${item.name} · ${item.currency.format(item.amount)}'),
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

  @override
  Widget build(BuildContext context) {
    final rows =
        data
            .where(
              (p) => goals
                  ? p.type.goal
                  : !p.type.goal && DateUtils.isSameMonth(month, p.date),
            )
            .toList()
          ..sort(
            (a, b) =>
                goals ? a.date.compareTo(b.date) : b.date.compareTo(a.date),
          );
    final totals = ExchangeTotals(rows);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('多币种与目标'),
        actions: [
          IconButton(
            tooltip: goals ? '新建目标' : '添加流水',
            onPressed: busy ? null : () => edit(),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              itemCount: rows.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('多币种流水')),
                          ButtonSegment(value: true, label: Text('储蓄目标')),
                        ],
                        selected: {goals},
                        showSelectedIcon: false,
                        onSelectionChanged: busy
                            ? null
                            : (s) => setState(() => goals = s.single),
                      ),
                      if (busy) const LinearProgressIndicator(),
                      if (!goals) ...[
                        Row(
                          children: [
                            IconButton(
                              onPressed: () => setState(
                                () => month = DateTime(
                                  month.year,
                                  month.month - 1,
                                ),
                              ),
                              tooltip: '上个月',
                              icon: const Icon(LucideIcons.chevronLeft),
                            ),
                            Expanded(
                              child: Text(
                                '${month.year}年${month.month}月',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(
                                () => month = DateTime(
                                  month.year,
                                  month.month + 1,
                                ),
                              ),
                              tooltip: '下个月',
                              icon: const Icon(LucideIcons.chevronRight),
                            ),
                          ],
                        ),
                        Text(
                          '已折算结余 ¥${yuan(totals.net)}',
                          style: theme.textTheme.titleLarge,
                        ),
                        if (totals.missing > 0)
                          Text(
                            '缺少汇率 · ${totals.missing} 笔未计入',
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        Wrap(
                          spacing: 16,
                          children: [
                            for (final entry in totals.original.entries)
                              Text(entry.key.format(entry.value)),
                          ],
                        ),
                      ],
                      const Divider(height: 24),
                      if (rows.isEmpty)
                        Text(
                          goals ? '暂无储蓄目标' : '本月暂无多币种流水',
                          textAlign: TextAlign.center,
                        ),
                    ],
                  );
                }
                final p = rows[index - 1], c = p.currency;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: busy ? null : () => edit(p),
                  title: Text('${p.name} · ${p.type.label}'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (goals) ...[
                        if (p.type == PlanType.trip &&
                            p.currency == Currency.cny)
                          TextButton.icon(
                            icon: const Icon(LucideIcons.plane),
                            label: const Text('预算与报销'),
                            onPressed: () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => TripBudgetPage(
                                  budget: TripBudget(p, data),
                                  orders: widget.orders,
                                ),
                              ),
                            ),
                          ),
                        Text('${c.format(p.saved)} / ${c.format(p.amount)}'),
                        LinearProgressIndicator(
                          value: (p.saved / p.amount).clamp(0, 1),
                        ),
                        Text(
                          '${isoDay(p.date)} · ${p.remaining == 0 ? "已达标" : "还差 ${c.format(p.remaining)}"}',
                        ),
                      ] else ...[
                        Text('${isoDay(p.date)} · ${c.format(p.signed)}'),
                        if (p.trip != null)
                          Text(
                            '${data.where((v) => v.id == p.trip!.id).firstOrNull?.name ?? "旅行"} · ${p.trip!.claim.label}',
                          ),
                        if (p.rate != null)
                          Text(
                            '${p.source} · ${decimal(p.rate!)} · ¥${yuan(p.cny!)}',
                          )
                        else if (p.cny == null)
                          const Text('待补汇率'),
                      ],
                    ],
                  ),
                  trailing: IconButton(
                    tooltip: '删除',
                    icon: const Icon(LucideIcons.trash2),
                    onPressed: busy ? null : () => remove(p),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanForm extends StatefulWidget {
  const _PlanForm({
    this.orders,
    required this.old,
    required this.goals,
    required this.date,
    required this.trips,
  });
  final List<MoneyPlan> trips;
  final MemoryStore? orders;
  final MoneyPlan? old;
  final bool goals;
  final DateTime date;
  @override
  State<_PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends State<_PlanForm> {
  late String? legId = widget.old?.trip?.legId;
  Future<void> pickOrder() async {
    try {
      final rows = await travelRows(widget.orders);
      if (!mounted) return;
      if (rows.isEmpty) throw const FormatException('暂无行程订单');
      final picked = await showModalBottomSheet<Reservation>(
        context: context,
        useSafeArea: true,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            for (final row in rows)
              ListTile(
                title: Text(
                  '${row.current['名称']} · ${row.current.state.label}',
                ),
                subtitle: Text(
                  '${row.current.route}\n${row.current['开始']} · ${row.current['订单号']}',
                ),
                onTap: () => Navigator.pop(ctx, row),
              ),
          ],
        ),
      );
      if (mounted && picked != null) {
        setState(() {
          order = picked.current['订单号'];
          legId = picked.record.id;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException ? e.message : '行程暂不可用');
      }
    }
  }

  late String tripId = widget.old?.trip?.id ?? '',
      order = widget.old?.trip?.order ?? '',
      receipt = widget.old?.trip?.receipt ?? '';
  late TripClaim claim = widget.old?.trip?.claim ?? TripClaim.personal;
  late final old = widget.old;
  late var date = old?.date ?? widget.date;
  late var currency =
      old?.currency ?? (widget.goals ? Currency.cny : Currency.usd);
  late var type =
      old?.type ?? (widget.goals ? PlanType.saving : PlanType.expense);
  late String name = old?.name ?? '',
      amount = old == null ? '' : format(old!.amount),
      saved = old == null ? '' : format(old!.saved);
  late String rate = old?.rate == null ? '' : decimal(old!.rate!),
      source = old?.source ?? '';
  String? error;
  String format(int n) => currency.scale == 1 ? n.toString() : yuan(n);
  void submit() {
    try {
      final fx = !widget.goals && currency != Currency.cny;
      Navigator.pop(
        context,
        MoneyPlan(
          id: old?.id,
          name: name.trim(),
          type: type,
          date: date,
          currency: currency,
          amount: currency.parse(amount),
          saved:
              !widget.goals ||
                  saved.trim().isEmpty ||
                  RegExp(r'^0(?:\.00?)?$').hasMatch(saved.trim())
              ? 0
              : currency.parse(saved),
          rate: fx && rate.trim().isNotEmpty ? millionths(rate) : null,
          source: fx ? source.trim() : '',
          trip: type == PlanType.expense && tripId.isNotEmpty
              ? TripLink(
                  tripId,
                  order: order.trim(),
                  legId: legId,
                  receipt: receipt.trim(),
                  claim: claim,
                )
              : null,
        ),
      );
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget field(
    String label,
    String initial,
    ValueChanged<String> change, {
    bool numeric = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      initialValue: initial,
      onChanged: change,
      maxLength: numeric ? null : 100,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  );
  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          MediaQuery.viewInsetsOf(context).bottom + 18,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<PlanType>(
              initialValue: type,
              decoration: const InputDecoration(labelText: '类型'),
              items: [
                for (final t in PlanType.values)
                  if (t.goal == widget.goals)
                    DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (v) => setState(() => type = v!),
            ),
            field(widget.goals ? '目标名称' : '商户或摘要', name, (s) => name = s),
            const SizedBox(height: 10),
            DropdownButtonFormField<Currency>(
              initialValue: currency,
              decoration: const InputDecoration(labelText: '币种'),
              items: [
                for (final c in Currency.values)
                  DropdownMenuItem(
                    value: c,
                    child: Text('${c.code} · ${c.label}'),
                  ),
              ],
              onChanged: (v) => setState(() {
                if (currency != v) {
                  rate = '';
                  source = '';
                }
                currency = v!;
              }),
            ),
            field(
              widget.goals ? '目标金额' : '原币金额',
              amount,
              (s) => amount = s,
              numeric: true,
            ),
            if (widget.goals)
              field('已存金额', saved, (s) => saved = s, numeric: true)
            else if (currency != Currency.cny)
              KeyedSubtree(
                key: ValueKey(currency),
                child: Column(
                  children: [
                    field('每单位折合人民币（选填）', rate, (s) => rate = s, numeric: true),
                    field('汇率来源', source, (s) => source = s),
                  ],
                ),
              ),
            if (type == PlanType.expense && widget.trips.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: tripId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '关联旅行'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('不关联')),
                  for (final p in widget.trips)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(p.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => tripId = v!),
              ),
              if (tripId.isNotEmpty) ...[
                if (legId == null)
                  field('行程订单号', order, (v) => order = v)
                else
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('订单 · $order'),
                    trailing: IconButton(
                      tooltip: '解除订单关联',
                      onPressed: () => setState(() {
                        legId = null;
                        order = '';
                      }),
                      icon: const Icon(LucideIcons.unlink),
                    ),
                  ),
                if (widget.orders != null || canReadTrips)
                  TextButton.icon(
                    onPressed: pickOrder,
                    icon: const Icon(LucideIcons.plane),
                    label: const Text('选择行程订单'),
                  ),
                field('报销凭证号', receipt, (v) => receipt = v),
                const SizedBox(height: 12),
                DropdownButtonFormField<TripClaim>(
                  initialValue: claim,
                  decoration: const InputDecoration(labelText: '旅行报销'),
                  items: [
                    for (final k in TripClaim.values)
                      DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                  onChanged: (v) => setState(() => claim = v!),
                ),
              ],
            ],
            TextButton.icon(
              icon: const Icon(LucideIcons.calendarDays),
              label: Text(
                '${widget.goals ? "截止日期" : "交易及汇率日期"} · ${isoDay(date)}',
              ),
              onPressed: () async {
                final d = await chooseDay(context, date);
                if (d != null && mounted) setState(() => date = d);
              },
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.check),
              onPressed: submit,
              label: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}
