import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'ledger_data.dart';
import 'planner.dart';
import 'settlement.dart';
import 'cashflow.dart';

String calendarFile(Iterable<Position> records, DateTime now) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//AI Assistant//Finance//ZH',
  ];
  final stamp = now
      .toUtc()
      .toIso8601String()
      .split('.')
      .first
      .replaceAll(RegExp('[-:]'), '');
  for (final p in records.where((p) => p.active)) {
    final date = isoDay(p.date).replaceAll('-', '');
    final name = p.name
        .replaceAll(RegExp(r'[\r\n,;\\]'), ' ')
        .characters
        .take(10)
        .toString();
    lines.addAll([
      'BEGIN:VEVENT',
      'UID:${p.id}-$date@assistant.local',
      'DTSTAMP:${stamp}Z',
      'DTSTART:${date}T090000',
      'DURATION:PT15M',
      'SUMMARY:${p.kind == FinanceKind.card ? '信用卡还款' : '订阅续费'} $name',
      'BEGIN:VALARM',
      'TRIGGER:-P1D',
      'ACTION:DISPLAY',
      'DESCRIPTION:到期提醒',
      'END:VALARM',
      'END:VEVENT',
    ]);
  }
  return [...lines, 'END:VCALENDAR', ''].join('\r\n');
}

class Holdings extends StatefulWidget {
  const Holdings({
    super.key,
    required this.data,
    required this.save,
    required this.initial,
  });
  final Book data;
  final Future<bool> Function(Book) save;
  final FinanceKind initial;
  @override
  State<Holdings> createState() => _HoldingsState();
}

class _HoldingsState extends State<Holdings> {
  late Book data = widget.data;
  late FinanceKind kind = widget.initial;
  bool saving = false;
  Future<void> persist(Position p, {bool remove = false}) async {
    if (saving) return;
    await commit(data.replacePosition(p, remove: remove));
  }

  Future<void> commit(Book next) async {
    if (saving) return;
    setState(() => saving = true);
    final success = await widget.save(next);
    if (!mounted) return;
    setState(() {
      saving = false;
      if (success) data = next;
    });
  }

  Future<void> edit([Position? existing]) async {
    final result = await editPosition(context, kind, existing);
    if (result != null && mounted) await persist(result);
  }

  Future<void> action(Position p, String op) async {
    if (op == 'statement') {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => AccountStatement(book: data, account: p),
        ),
      );
      return;
    }
    if (op == 'pause') {
      await persist(p.change(paused: !p.paused));
      return;
    }
    if (op == 'pay' || op == 'renew') {
      final next = await showModalBottomSheet<Book>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => SettlementSheet(book: data, target: p),
      );
      if (next != null && mounted) await commit(next);
      return;
    }
    if (data.items.any((b) => b.accountId == p.id)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('账户仍有关联流水，无法删除')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: Text(p.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await persist(p, remove: true);
  }

  Future<void> history() async {
    final next = await Navigator.push<Book>(
      context,
      MaterialPageRoute(builder: (_) => PaymentHistory(data: data)),
    );
    if (next != null && mounted) await commit(next);
  }

  @override
  Widget build(BuildContext context) {
    final today = day(DateTime.now());
    final rows = data.positions.where((e) => e.kind == kind).toList()
      ..sort(
        (a, b) => a.active == b.active
            ? a.date.compareTo(b.date)
            : a.active
            ? -1
            : 1,
      );
    final due = data.due(today);
    final monthly = data.positions
        .where((p) => p.kind == FinanceKind.subscription && !p.paused)
        .fold(0, (n, p) => n + p.cents * (12 ~/ p.period));
    return Scaffold(
      appBar: AppBar(
        title: const Text('账单与资产'),
        actions: [
          IconButton(
            tooltip: '付款历史',
            onPressed: saving ? null : history,
            icon: const Icon(LucideIcons.history),
          ),
          IconButton(
            tooltip: '导出下次还款和续费日历',
            icon: const Icon(LucideIcons.calendarPlus),
            onPressed: !data.positions.any((p) => p.active)
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      final uri = await FilePicker.saveFile(
                        fileName: 'finance-${isoDay(today)}.ics',
                        bytes: utf8.encode(
                          calendarFile(data.positions, DateTime.now()),
                        ),
                      );
                      if (mounted && (uri != null || kIsWeb)) {
                        messenger.showSnackBar(
                          const SnackBar(content: Text('已导出日历文件，请在日历中导入')),
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        messenger.showSnackBar(
                          const SnackBar(content: Text('导出失败')),
                        );
                      }
                    }
                  },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              children: [
                const Text('净资产（元）'),
                Text(
                  yuan(data.netWorth),
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Wrap(
                  spacing: 16,
                  children: [
                    Text('资产 ¥${yuan(data.balance(FinanceKind.asset))}'),
                    Text('负债含卡账 ¥${yuan(data.liabilities)}'),
                  ],
                ),
                if (due.isNotEmpty) ...[
                  const Divider(height: 28),
                  Text(
                    '逾期及未来七天 · ${due.length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final p in due)
                    ListTile(
                      leading: Icon(
                        p.kind == FinanceKind.card
                            ? LucideIcons.creditCard
                            : LucideIcons.calendarClock,
                        color: p.date.isBefore(today)
                            ? Theme.of(context).colorScheme.error
                            : null,
                      ),
                      title: Text(p.name),
                      subtitle: Text(
                        '${p.date.isBefore(today) ? '已逾期 · ' : ''}${relativeDay(p.date, today)}',
                      ),
                      trailing: Text('¥${yuan(p.outstanding)}'),
                      onTap: () => setState(() => kind = p.kind),
                    ),
                ],
                const Divider(height: 24),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final k in FinanceKind.values)
                      ChoiceChip(
                        label: Text(k.label),
                        selected: kind == k,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => kind = k),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (kind == FinanceKind.subscription)
                  Text(
                    '月均费用 ¥${yuan((monthly / 12).round())} · 年化 ¥${yuan(monthly)}',
                  ),
                if (kind == FinanceKind.card)
                  Text('待还 ¥${yuan(data.balance(kind))}'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      icon: const Icon(LucideIcons.chartColumn),
                      label: const Text('支出预测'),
                      onPressed: saving
                          ? null
                          : () => showForecast(context, data),
                    ),
                    if (kind == FinanceKind.asset && rows.length >= 2)
                      TextButton.icon(
                        icon: const Icon(LucideIcons.arrowLeftRight),
                        label: const Text('记录转账'),
                        onPressed: saving
                            ? null
                            : () async {
                                final result = await transferSheet(
                                  context,
                                  data,
                                );
                                if (mounted && result != null) {
                                  await commit(result);
                                }
                              },
                      ),
                  ],
                ),
                for (final p in rows)
                  ListTile(
                    title: Text(p.name),
                    onTap: saving ? null : () => edit(p),
                    subtitle: Text(switch (kind) {
                      FinanceKind.card =>
                        p.outstanding == 0
                            ? '已结清 · ¥${yuan(p.cents)}'
                            : '${isoDay(p.date)} 到期 · 已还 ¥${yuan(p.paid)}',
                      FinanceKind.subscription =>
                        p.paused
                            ? '已暂停'
                            : '${isoDay(p.date)} · 每 ${p.period} 个月',
                      _ => '截至 ${isoDay(p.date)}',
                    }),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('¥${yuan(p.outstanding)}'),
                        PopupMenuButton<String>(
                          enabled: !saving,
                          tooltip: '管理记录',
                          onSelected: (op) => action(p, op),
                          itemBuilder: (_) => [
                            if (p.kind == FinanceKind.asset)
                              const PopupMenuItem(
                                value: 'statement',
                                child: Text('账户明细'),
                              ),
                            if (p.kind == FinanceKind.card && p.outstanding > 0)
                              const PopupMenuItem(
                                value: 'pay',
                                child: Text('记录还款'),
                              ),
                            if (p.kind == FinanceKind.subscription) ...[
                              if (!p.paused)
                                const PopupMenuItem(
                                  value: 'renew',
                                  child: Text('已续费'),
                                ),
                              PopupMenuItem(
                                value: 'pause',
                                child: Text(p.paused ? '恢复跟踪' : '暂停跟踪'),
                              ),
                            ],
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('删除'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: saving ? null : () => edit(),
                  icon: const Icon(LucideIcons.plus),
                  label: Text('添加${kind.label}'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<Position?> editPosition(
  BuildContext context,
  FinanceKind kind,
  Position? old,
) {
  String name = old?.name ?? '', amount = old == null ? '' : yuan(old.cents);
  var date = old?.date ?? day(DateTime.now());
  int period = old?.period ?? 1;
  String? error;
  return showModalBottomSheet<Position>(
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
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(kind.label, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: name,
                onChanged: (s) => name = s,
                decoration: InputDecoration(
                  labelText: kind == FinanceKind.card ? '卡片别名' : '名称',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: amount,
                onChanged: (s) => amount = s,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: kind == FinanceKind.card ? '本期应还总额（元）' : '金额（元）',
                ),
              ),
              if (kind == FinanceKind.subscription)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final n in [1, 3, 12])
                      ChoiceChip(
                        label: Text({1: '每月', 3: '每季', 12: '每年'}[n]!),
                        selected: n == period,
                        onSelected: (_) => refresh(() => period = n),
                      ),
                  ],
                ),
              TextButton.icon(
                icon: const Icon(LucideIcons.calendarDays),
                label: Text(
                  '${switch (kind) {
                    FinanceKind.card => '还款日',
                    FinanceKind.subscription => '下次续费',
                    _ => '估值日期',
                  }} · ${isoDay(date)}',
                ),
                onPressed: () async {
                  final d = await chooseDay(ctx, date);
                  if (d != null && ctx.mounted) refresh(() => date = d);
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
                    if (name.trim().isEmpty) {
                      throw const FormatException('请输入名称');
                    }
                    final cents =
                        kind == FinanceKind.asset &&
                            RegExp(r'^0(?:\.0{1,2})?$').hasMatch(amount.trim())
                        ? 0
                        : parseCents(amount);
                    if (cents < (old?.paid ?? 0)) {
                      throw const FormatException('应还总额不能低于已还金额');
                    }
                    Navigator.pop(
                      ctx,
                      Position(
                        kind,
                        name.trim(),
                        cents,
                        date,
                        id: old?.id,
                        period: period,
                        paid: old?.paid ?? 0,
                        paused: old?.paused ?? false,
                        anchor: old?.date == date ? old?.anchor : null,
                      ),
                    );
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
}
