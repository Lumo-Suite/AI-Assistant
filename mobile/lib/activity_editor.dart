import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';
import 'life_history.dart';
import 'planner.dart';

List<ActivityKind> activitiesFor(Subject subject) => switch (subject) {
  Subject.purchase || Subject.parcel => [
    ActivityKind.quote,
    ActivityKind.buy,
    ActivityKind.ship,
    ActivityKind.transit,
    ActivityKind.dispatch,
    ActivityKind.delivered,
    ActivityKind.returnRequest,
    ActivityKind.refund,
    ActivityKind.maintenance,
  ],
  Subject.vehicle => [
    ActivityKind.insurance,
    ActivityKind.inspection,
    ActivityKind.maintenance,
    ActivityKind.parking,
    ActivityKind.charge,
  ],
  Subject.housing => [
    ActivityKind.rent,
    ActivityKind.property,
    ActivityKind.water,
    ActivityKind.electricity,
    ActivityKind.gas,
    ActivityKind.broadband,
    ActivityKind.renewed,
  ],
  Subject.insurance => [
    ActivityKind.insurance,
    ActivityKind.claim,
    ActivityKind.payout,
    ActivityKind.renewed,
  ],
  Subject.contract => [
    ActivityKind.signed,
    ActivityKind.payment,
    ActivityKind.renewed,
  ],
  Subject.family => [
    ActivityKind.assigned,
    ActivityKind.gift,
    ActivityKind.supplies,
  ],
  Subject.pet => [
    ActivityKind.vaccine,
    ActivityKind.deworm,
    ActivityKind.checkup,
    ActivityKind.supplies,
  ],
  Subject.customer => [
    ActivityKind.conversation,
    ActivityKind.opportunity,
    ActivityKind.proposal,
    ActivityKind.won,
    ActivityKind.lost,
  ],
  Subject.career => [
    ActivityKind.application,
    ActivityKind.match,
    ActivityKind.conversation,
    ActivityKind.interview,
    ActivityKind.offer,
    ActivityKind.declined,
  ],
  _ => const [],
};

class ActivityEditor extends StatelessWidget {
  const ActivityEditor({
    super.key,
    required this.subject,
    required this.rows,
    required this.onChanged,
  });
  final Subject subject;
  final List<Activity> rows;
  final ValueChanged<List<Activity>> onChanged;
  Future<void> edit(
    BuildContext context, {
    Activity? old,
    Activity? payment,
    bool legacy = false,
  }) async {
    final verifying =
        payment != null || legacy || old?.kind == ActivityKind.verification;
    final options = verifying
        ? {ActivityKind.verification}
        : {if (old != null) old.kind, ...activitiesFor(subject)};
    final h = History(rows);
    final id = payment?.paymentId ?? old?.paymentId;
    final source = verifying && id != null
        ? rows.firstWhere((r) => r.kind.isPayment && r.paymentId == id)
        : null;
    final remaining = id == null ? h.legacyBalance : h.balances[id]!;
    var kind = options.first,
        date = old?.date ?? day(DateTime.now()),
        detail = old?.detail ?? '',
        amount = old?.cents != null
            ? yuan(old!.cents!)
            : verifying
            ? yuan(remaining)
            : '';
    String? error;
    final result = await showDialog<List<Activity>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void submit({bool delete = false}) {
            try {
              final next = [...rows];
              if (delete) {
                next.remove(old);
              } else {
                final entry = Activity(
                  kind,
                  date,
                  detail.trim(),
                  paymentId: verifying
                      ? id
                      : kind.isPayment
                      ? (old?.kind.isPayment == true
                            ? old!.paymentId
                            : const Uuid().v4())
                      : null,
                  cents: amount.trim().isEmpty
                      ? null
                      : parseCents(amount.trim()),
                );
                if (old == null) {
                  next.add(entry);
                } else {
                  next[next.indexOf(old)] = entry;
                }
              }
              History(next);
              Navigator.pop(ctx, next);
            } on FormatException catch (e) {
              refresh(() => error = e.message);
            }
          }

          return AlertDialog(
            title: Text(
              verifying
                  ? '核对缴费'
                  : old == null
                  ? '添加记录'
                  : '编辑记录',
            ),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (verifying)
                  Text(source?.label ?? '旧记录累计核对')
                else
                  DropdownButtonFormField<ActivityKind>(
                    initialValue: kind,
                    items: [
                      for (final k in options)
                        DropdownMenuItem(value: k, child: Text(k.label)),
                    ],
                    onChanged: (v) => refresh(() => kind = v!),
                  ),
                TextFormField(
                  initialValue: detail,
                  maxLength: 500,
                  maxLines: 3,
                  minLines: 1,
                  decoration: InputDecoration(
                    labelText: kind == ActivityKind.quote ? '商家' : '明细与来源',
                  ),
                  onChanged: (v) => detail = v,
                ),
                TextFormField(
                  initialValue: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: kind.requiresAmount ? '金额（元）' : '金额（选填）',
                  ),
                  onChanged: (v) => amount = v,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(isoDay(date)),
                  trailing: const Icon(LucideIcons.calendarDays),
                  onTap: () async {
                    final d = await chooseDay(ctx, date);
                    if (d != null && ctx.mounted) refresh(() => date = d);
                  },
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
              ],
            ),
            actions: [
              if (old != null)
                IconButton(
                  icon: const Icon(LucideIcons.trash2),
                  tooltip: '移除记录',
                  onPressed: () => submit(delete: true),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: submit, child: const Text('确认')),
            ],
          );
        },
      ),
    );
    if (result != null && context.mounted) onChanged(result);
  }

  @override
  Widget build(BuildContext context) {
    final history = History(rows);
    final payments = {
      for (final row in rows)
        if (row.kind.isPayment && row.paymentId != null) row.paymentId!: row,
    };
    final ordered = rows.reversed.toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final s in history.summary) Text(s),
        if (history.legacyBalance > 0)
          TextButton.icon(
            icon: const Icon(LucideIcons.listChecks),
            label: const Text('核对旧记录'),
            onPressed: () => edit(context, legacy: true),
          ),
        if (ordered.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('历史记录 · ${ordered.length}'),
            children: [
              for (final row in ordered)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.kind.label),
                  subtitle: Text(
                    [
                      '${isoDay(row.date)} · ${row.detail}${row.cents == null ? "" : " · ¥${yuan(row.cents!)}"}',
                      if (row.kind.isPayment && row.paymentId != null)
                        history.balances[row.paymentId] == 0
                            ? '已核对'
                            : '待核对 ¥${yuan(history.balances[row.paymentId]!)}',
                      if (row.kind == ActivityKind.verification)
                        payments[row.paymentId]?.label ?? '旧记录累计核对',
                    ].join('\n'),
                  ),
                  trailing:
                      row.kind.isPayment &&
                          (history.balances[row.paymentId] ?? 0) > 0
                      ? IconButton(
                          icon: const Icon(LucideIcons.listChecks),
                          tooltip: '核对本笔缴费',
                          onPressed: () => edit(context, payment: row),
                        )
                      : const Icon(LucideIcons.pencil),
                  onTap: () => edit(context, old: row),
                ),
            ],
          ),
        if (activitiesFor(subject).isNotEmpty)
          TextButton.icon(
            icon: const Icon(LucideIcons.listPlus),
            label: const Text('添加记录'),
            onPressed: () => edit(context),
          ),
      ],
    );
  }
}
