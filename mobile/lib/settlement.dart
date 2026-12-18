import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'ledger_data.dart';

class SettlementSheet extends StatefulWidget {
  const SettlementSheet({super.key, required this.book, required this.target});
  final Book book;
  final Position target;
  @override
  State<SettlementSheet> createState() => _SettlementSheetState();
}

class _SettlementSheetState extends State<SettlementSheet> {
  late final target = widget.target;
  late final renewal = target.kind == FinanceKind.subscription;
  late final accounts = widget.book.positions
      .where((e) => e.kind == FinanceKind.asset)
      .toList();
  late String amount = yuan(target.outstanding);
  late String? accountId = accounts.isEmpty ? '' : null;
  DateTime date = day(DateTime.now());
  String? receiptId, error;
  int? get cents {
    try {
      return parseCents(amount);
    } on FormatException {
      return null;
    }
  }

  Position? get account => accounts.where((p) => p.id == accountId).firstOrNull;
  void submit() {
    try {
      if (accountId == null) throw const FormatException('请选择付款账户或账外付款');
      final result = widget.book.settle(
        target,
        date: date,
        amount: parseCents(amount),
        account: account,
        receipt: widget.book.items.where((b) => b.id == receiptId).firstOrNull,
        separate: receiptId == '',
      );
      Navigator.pop(context, result);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final matches = renewal
        ? widget.book.matches(date, target.cents)
        : <Bill>[];
    final source = account;
    final n = cents;
    final colors = Theme.of(context).colorScheme;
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
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    renewal ? '记录续费' : '记录还款',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(LucideIcons.x),
                ),
              ],
            ),
            Text(target.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            if (renewal)
              Text(
                '¥${yuan(target.cents)} · 下次续费 ${isoDay(target.renew().date)}',
              )
            else
              TextFormField(
                initialValue: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: '已还金额（元）'),
                onChanged: (v) => setState(() {
                  amount = v;
                  error = null;
                }),
              ),
            TextButton.icon(
              icon: const Icon(LucideIcons.calendarDays),
              label: Text('付款日期 · ${isoDay(date)}'),
              onPressed: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(2000),
                  lastDate: day(DateTime.now()),
                );
                if (d != null && mounted) {
                  setState(() {
                    date = d;
                    receiptId = null;
                    error = null;
                  });
                }
              },
            ),
            if (accounts.isNotEmpty)
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: accountId,
                decoration: const InputDecoration(labelText: '付款账户'),
                items: [
                  for (final p in accounts)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        '${p.name} · ¥${yuan(p.cents)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(value: '', child: Text('账外付款或余额已更新')),
                ],
                onChanged: (v) => setState(() {
                  accountId = v;
                  error = null;
                }),
              ),
            if (source != null && n != null)
              ListTile(
                title: Text(
                  '付款后余额 ¥${yuan(source.cents - n)}',
                  style: TextStyle(
                    color: n > source.cents ? colors.error : colors.primary,
                  ),
                ),
              )
            else if (accountId == '')
              const ListTile(title: Text('不调整已登记的资产余额')),
            if (renewal && matches.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey(date),
                isExpanded: true,
                initialValue: receiptId,
                decoration: const InputDecoration(labelText: '发现同日同额支出'),
                items: [
                  for (final b in matches)
                    DropdownMenuItem(
                      value: b.id,
                      child: Text(
                        '关联 · ${b.category} ${b.note}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(value: '', child: Text('另记一笔支出')),
                ],
                onChanged: (v) => setState(() {
                  receiptId = v;
                  error = null;
                }),
              ),
            if (renewal && matches.isEmpty) Text('新增支出 ¥${yuan(target.cents)}'),
            if (!renewal && n != null && n <= target.outstanding)
              Text('剩余应还 ¥${yuan(target.outstanding - n)}'),
            if (error != null)
              Text(error!, style: TextStyle(color: colors.error)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: submit,
              icon: const Icon(LucideIcons.check),
              label: Text(renewal ? '确认续费记录' : '确认还款记录'),
            ),
          ],
        ),
      ),
    );
  }
}

class PaymentHistory extends StatelessWidget {
  const PaymentHistory({super.key, required this.data, this.focus});
  final Book data;
  final Settlement? focus;
  Future<void> undo(BuildContext context, Settlement payment) async {
    try {
      final next = data.reverse(payment);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('撤销本次记录？'),
          content: Text(
            [
              '${payment.before.name} · ¥${yuan(payment.amount)}',
              if (payment.account != null)
                '恢复账户余额 ¥${yuan(payment.account!.cents)}',
              if (payment.transfer) '恢复转入前余额 ¥${yuan(payment.before.cents)}',
              if (payment.created) payment.transfer ? '删除转账手续费' : '删除本次新增的续费支出',
              if (payment.receipt != null && !payment.created) '保留已关联的原始支出',
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认撤销'),
            ),
          ],
        ),
      );
      if (ok == true && context.mounted) Navigator.pop(context, next);
    } on FormatException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('付款历史')),
    body: SafeArea(
      child: data.history.isEmpty
          ? const Center(child: Text('暂无还款或续费记录'))
          : ListView.separated(
              padding: const EdgeInsets.all(18),
              itemCount: focus == null ? data.history.length : 1,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (_, i) {
                final p = focus ?? data.history[i],
                    card = p.before.kind == FinanceKind.card;
                return ListTile(
                  title: Text('${p.before.name} · ¥${yuan(p.amount)}'),
                  subtitle: Text(
                    [
                      '${isoDay(p.date)} · ${p.account?.name ?? '未调整资产余额'}',
                      if (p.transfer)
                        '转入 · 手续费 ¥${yuan(p.fee)}'
                      else if (card)
                        '还款后待还 ¥${yuan(p.after.outstanding)}'
                      else
                        '${p.created ? '新增支出' : '关联原支出'} · 下次 ${isoDay(p.after.date)}',
                    ].join('\n'),
                  ),
                  trailing: IconButton(
                    tooltip: '撤销付款',
                    icon: const Icon(LucideIcons.undo2),
                    onPressed: () => undo(context, p),
                  ),
                );
              },
            ),
    ),
  );
}
