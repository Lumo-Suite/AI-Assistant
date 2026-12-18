import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'ledger_data.dart';

class Finding {
  Finding(
    this.title,
    this.reason,
    List<Object> identity, {
    this.bills = const [],
  }) : key = sha256.convert(utf8.encode(jsonEncode(identity))).toString();
  final String key, title, reason;
  final List<Bill> bills;
}

class Spending {
  Spending(Book data, DateTime month, DateTime today) {
    final current = Book.key(month) == Book.key(today);
    final first = DateTime(month.year, month.month - 5);
    final start = DateTime(month.year, month.month);
    final end = current
        ? DateTime(today.year, today.month, today.day + 1)
        : DateTime(month.year, month.month + 1);
    final groups = <(String, int, String), List<Bill>>{};
    final baseline = <String, List<int>>{};
    final recent = <Bill>[];
    for (var i = 0; i < 6; i++) {
      totals[Book.key(DateTime(first.year, first.month + i))] = 0;
    }
    for (final b in data.items) {
      if (b.date.isBefore(first) || !b.date.isBefore(end) || b.netCents >= 0) {
        continue;
      }
      final key = Book.key(b.date);
      totals[key] = totals[key]! - b.netCents;
      if (b.date.isBefore(start)) {
        if (!b.date.isBefore(DateTime(start.year, start.month - 3))) {
          (baseline[b.category] ??= []).add(-b.netCents);
        }
        continue;
      }
      recent.add(b);
      final name = b.note.split(' · ').first.trim().toLowerCase();
      if (name.isNotEmpty && b.refunds.isEmpty && !data.linked(b.id)) {
        (groups[(isoDay(b.date), b.cents, name)] ??= []).add(b);
      }
    }
    for (final entry in groups.entries) {
      final rows = entry.value;
      if (rows.length < 2) continue;
      final (date, amount, name) = entry.key;
      findings.add(
        Finding(
          '疑似重复扣款 · $name',
          '$date 同一商户有 ${rows.length} 笔 ¥${yuan(-amount)} 支出',
          [
            'repeat',
            date,
            amount,
            name,
            rows.map((b) => b.id).toList()..sort(),
          ],
          bills: rows,
        ),
      );
    }
    for (final values in baseline.values) {
      values.sort();
    }
    for (final b in recent) {
      final values = baseline[b.category];
      if (values == null || values.length < 3) continue;
      final mid = values.length ~/ 2;
      final median = values.length.isOdd
          ? values[mid]
          : (values[mid] + values[mid - 1] + 1) ~/ 2;
      if (-b.netCents < math.max(10000, median * 3)) continue;
      findings.add(
        Finding(
          '疑似大额 · ${b.category}',
          '¥${yuan(-b.netCents)} · 前三个月同类 ${values.length} 笔中位数 ¥${yuan(median)}，本次达到 3 倍且不少于 ¥100',
          ['large', b.id, isoDay(b.date), b.category, b.netCents, median],
          bills: [b],
        ),
      );
    }
    if (!current) return;
    for (final p in data.positions.where(
      (p) => p.kind == FinanceKind.subscription && p.active,
    )) {
      subscriptions.add(p);
      Settlement? last;
      for (final e in data.history) {
        if (e.before.id != p.id ||
            e.before.period != p.period ||
            !e.date.isBefore(end)) {
          continue;
        }
        if (last == null || e.date.isAfter(last.date)) last = e;
      }
      if (last != null && p.cents > last.amount) {
        findings.add(
          Finding(
            '订阅涨价 · ${p.name}',
            '每 ${p.period} 个月 ¥${yuan(p.cents)}，${isoDay(last.date)} 实付 ¥${yuan(last.amount)}',
            ['rise', p.id, p.cents, p.period, last.id],
            bills: [?last.receipt],
          ),
        );
      }
      final used = data.lastUsed[p.id];
      if (used == null) continue;
      final days = DateTime.utc(
        today.year,
        today.month,
        today.day,
      ).difference(DateTime.utc(used.year, used.month, used.day)).inDays;
      if (days >= 30) {
        findings.add(
          Finding(
            '可能闲置 · ${p.name}',
            '上次登记使用距今 $days 天 · ${isoDay(p.date)} 续费 ¥${yuan(p.cents)}',
            ['idle', p.id, isoDay(used), isoDay(p.date)],
          ),
        );
      }
    }
  }
  final totals = <String, int>{};
  final findings = <Finding>[];
  final subscriptions = <Position>[];
}

extension StatusLabel on FindingStatus {
  String get label => switch (this) {
    FindingStatus.pending => '待核实',
    FindingStatus.confirmed => '已确认异常',
    FindingStatus.normal => '已确认正常',
  };
}

class SpendingPage extends StatefulWidget {
  const SpendingPage({
    super.key,
    required this.data,
    required this.month,
    required this.save,
  });
  final Book data;
  final DateTime month;
  final Future<bool> Function(Book) save;
  @override
  State<SpendingPage> createState() => _SpendingPageState();
}

class _SpendingPageState extends State<SpendingPage> {
  late Book data = widget.data;
  bool busy = false;
  Future<void> persist(Book next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (await widget.save(next) && mounted) setState(() => data = next);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> usage(Position p, DateTime now) async {
    final date = await showDatePicker(
      context: context,
      initialDate: data.lastUsed[p.id]?.isBefore(now) == true
          ? data.lastUsed[p.id]
          : now,
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (date != null && mounted) {
      await persist(data.copy(lastUsed: {...data.lastUsed, p.id: date}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final summary = Spending(data, widget.month, now);
    final peak = summary.totals.values.reduce(math.max);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('消费分析')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              children: [
                Text('近六个月支出', style: theme.textTheme.titleLarge),
                if (Book.key(widget.month) == Book.key(now))
                  Text('本月截至 ${isoDay(now)}'),
                const SizedBox(height: 12),
                for (final m in summary.totals.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Text(m.key),
                        const SizedBox(width: 12),
                        Expanded(
                          child: LinearProgressIndicator(
                            minHeight: 8,
                            value: peak == 0 ? 0 : m.value / peak,
                            color: m.key == Book.key(widget.month)
                                ? theme.colorScheme.primary
                                : theme.colorScheme.secondary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(child: Text('¥${yuan(m.value)}')),
                      ],
                    ),
                  ),
                const Divider(height: 30),
                Text(
                  '核对提醒 · ${summary.findings.length}',
                  style: theme.textTheme.titleMedium,
                ),
                if (busy) const LinearProgressIndicator(),
                if (summary.findings.isEmpty) const Text('暂无匹配的提醒'),
                for (final f in summary.findings)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(f.title),
                    subtitle: Text(
                      (data.reviews[f.key] ?? FindingStatus.pending).label,
                    ),
                    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(f.reason),
                      for (final b in f.bills)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(b.note.isEmpty ? b.category : b.note),
                          subtitle: Text(
                            '${isoDay(b.date)} · ¥${yuan(-b.netCents)} · ${b.reference ?? b.category}',
                          ),
                        ),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final s in FindingStatus.values)
                            ChoiceChip(
                              label: Text(s.label),
                              selected:
                                  (data.reviews[f.key] ??
                                      FindingStatus.pending) ==
                                  s,
                              onSelected: busy
                                  ? null
                                  : (_) {
                                      final next = {...data.reviews};
                                      if (s == FindingStatus.pending) {
                                        next.remove(f.key);
                                      } else {
                                        next[f.key] = s;
                                      }
                                      persist(data.copy(reviews: next));
                                    },
                            ),
                        ],
                      ),
                    ],
                  ),
                if (summary.subscriptions.isNotEmpty) ...[
                  const Divider(height: 30),
                  Text('订阅使用记录', style: theme.textTheme.titleMedium),
                  for (final p in summary.subscriptions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(p.name),
                      subtitle: Text(
                        data.lastUsed[p.id] == null
                            ? '未记录'
                            : '上次使用 ${isoDay(data.lastUsed[p.id]!)}',
                      ),
                      onTap: busy ? null : () => usage(p, now),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (data.lastUsed.containsKey(p.id))
                            IconButton(
                              tooltip: '清除使用日期',
                              icon: const Icon(LucideIcons.x),
                              onPressed: busy
                                  ? null
                                  : () => persist(
                                      data.copy(
                                        lastUsed: {...data.lastUsed}
                                          ..remove(p.id),
                                      ),
                                    ),
                            ),
                          IconButton(
                            tooltip: '登记使用日期',
                            icon: const Icon(LucideIcons.calendarDays),
                            onPressed: busy ? null : () => usage(p, now),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
