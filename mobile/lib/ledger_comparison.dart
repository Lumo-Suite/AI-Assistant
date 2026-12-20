import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'ledger_data.dart';
import 'ledger_delta.dart';
import 'money_plan.dart';
import 'portfolio.dart';

class _Change {
  _Change(this.section, this.key, this.before, this.after);
  final String section, key;
  final dynamic before, after;
  String get action => after == null
      ? '删除'
      : before == null
      ? '新增'
      : '变更';

  String describe(dynamic value) {
    switch (section) {
      case '关联流水':
        return DeltaRow.describeBill(value);
      case '账户与账单':
        final p = Position.decode(value);
        return '${p.kind.label} · ${p.name} · ¥${yuan(p.cents)} · ${isoDay(p.date)}'
            '${p.kind == FinanceKind.card ? " · 已还 ¥${yuan(p.paid)}" : ""}'
            '${p.kind == FinanceKind.subscription ? " · 每 ${p.period} 个月 · ${p.paused ? "暂停" : "续费"}" : ""}';
      case '付款记录':
        final event = Settlement.decode(value);
        return '${isoDay(event.date)} · ${event.before.name} · ¥${yuan(event.amount)}';
      case '计划与外币':
        final p = MoneyPlan.decode(value);
        return '${p.type.label} · ${p.name} · ${p.currency.format(p.amount)}'
            '${p.type.goal ? " · 已存 ${p.currency.format(p.saved)}" : ""}';
      case '持仓与贷款':
        final p = Contract.decode(value);
        final cents = switch (p) {
          Holding() => p.value,
          Loan() => p.principal,
        };
        return '${p.kind.label} · ${p.name} · ¥${yuan(cents)}';
      case '家庭分摊':
        final family = Household.decode(value);
        return '$key · ${family.members.join("、")} · 预算 ¥${yuan(family.budget)} · ${family.payers.length} 笔';
      case '核对状态':
        final status = switch (FindingStatus.values.byName(value)) {
          FindingStatus.pending => '待核对',
          FindingStatus.confirmed => '已确认',
          FindingStatus.normal => '正常',
        };
        return '$key · $status';
      default:
        return '$key · $value';
    }
  }
}

Fields _index(dynamic value) => value is List
    ? {for (final entry in value) entry['id'] as String: entry}
    : value ?? <String, dynamic>{};

List<_Change> _compare(DeltaRow row) {
  final differences = <_Change>[];
  for (final section in const {
    'items': '关联流水',
    'positions': '账户与账单',
    'history': '付款记录',
    'plans': '计划与外币',
    'contracts': '持仓与贷款',
    'households': '家庭分摊',
    'reviews': '核对状态',
    'lastUsed': '订阅使用日期',
  }.entries) {
    final left = _index(row.local?[section.key]);
    final right = _index(row.remote?[section.key]);
    for (final key in {...left.keys, ...right.keys}) {
      if (jsonEncode(left[key]) != jsonEncode(right[key])) {
        differences.add(_Change(section.value, key, left[key], right[key]));
      }
    }
  }
  return [
    for (final diff in differences)
      if (diff.after == null) diff,
    for (final diff in differences)
      if (diff.after != null) diff,
  ];
}

class LedgerComparison extends StatefulWidget {
  const LedgerComparison({super.key, required this.row});
  final DeltaRow row;
  @override
  State<LedgerComparison> createState() => _LedgerComparisonState();
}

class _LedgerComparisonState extends State<LedgerComparison> {
  late final changes = _compare(widget.row);
  @override
  Widget build(BuildContext context) {
    final removed = changes.where((e) => e.after == null).length;
    final added = changes.where((e) => e.before == null).length;
    if (changes.isEmpty) return const Text('记录顺序有变化');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('关联明细'),
      subtitle: Text(
        '删除 $removed · 变更 ${changes.length - added - removed} · 新增 $added',
      ),
      trailing: const Icon(LucideIcons.chevronRight),
      onTap: () => Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('关联明细')),
            body: SafeArea(
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: changes.length,
                separatorBuilder: (_, _) => const Divider(),
                itemBuilder: (context, index) {
                  final change = changes[index];
                  return ExpansionTile(
                    key: PageStorageKey(index),
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      '${change.section} · ${change.action}',
                      style: change.after == null
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            )
                          : null,
                    ),
                    subtitle: Text(
                      [
                        if (change.before != null)
                          '本机 · ${change.describe(change.before)}',
                        if (change.after != null)
                          '对方 · ${change.describe(change.after)}',
                      ].join('\n'),
                    ),
                    children: [
                      SelectableText(
                        const JsonEncoder.withIndent('  ')
                            .convert({'本机': change.before, '对方': change.after}),
                        key: const PageStorageKey('details'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
