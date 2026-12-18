import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'ledger_data.dart';
import 'actions.dart';
import 'agenda.dart';

typedef AccountLine = ({DateTime date, String title, int amount});

class AccountMonth {
  AccountMonth(Book book, Position account, DateTime month) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    closing = account.cents;
    void post(DateTime date, String title, int amount) {
      if (date.isBefore(start)) return;
      if (!date.isBefore(end)) {
        closing -= amount;
        return;
      }
      lines.add((date: date, title: title, amount: amount));
      if (amount > 0) {
        inflow += amount;
      } else {
        outflow -= amount;
      }
    }

    for (final b in book.items.where((b) => b.accountId == account.id)) {
      final name = b.note.isEmpty ? b.category : b.note;
      post(b.date, name, b.cents);
      for (final r in b.refunds.where((r) => r.arrived)) {
        post(r.date, '退款 · $name', r.cents);
      }
    }
    for (final e in book.history) {
      if (e.account?.id == account.id) {
        final label = e.transfer
            ? '转出'
            : e.receipt == null
            ? '还款'
            : '续费';
        post(e.date, '$label · ${e.before.name}', -e.amount);
        if (e.fee > 0) post(e.date, '转账手续费', -e.fee);
      }
      if (e.transfer && e.before.id == account.id) {
        post(e.date, '转入 · ${e.account!.name}', e.amount);
      }
    }
    lines.sort((a, b) => b.date.compareTo(a.date));
  }
  final lines = <AccountLine>[];
  int inflow = 0, outflow = 0, closing = 0;
  int get opening => closing - inflow + outflow;
}

class AccountStatement extends StatefulWidget {
  const AccountStatement({
    super.key,
    required this.book,
    required this.account,
  });
  final Book book;
  final Position account;
  @override
  State<AccountStatement> createState() => _StatementState();
}

class _StatementState extends State<AccountStatement> {
  DateTime month = DateTime.now();
  @override
  Widget build(BuildContext context) {
    final m = AccountMonth(widget.book, widget.account, month);
    void move(int delta) =>
        setState(() => month = DateTime(month.year, month.month + delta));
    return Scaffold(
      appBar: AppBar(title: Text(widget.account.name)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              itemCount: 1 + m.lines.length,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: '上个月',
                            onPressed: () => move(-1),
                            icon: const Icon(LucideIcons.chevronLeft),
                          ),
                          Expanded(
                            child: Text(
                              Book.key(month),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          IconButton(
                            tooltip: '下个月',
                            onPressed: () => move(1),
                            icon: const Icon(LucideIcons.chevronRight),
                          ),
                        ],
                      ),
                      Text('推算期初 ¥${yuan(m.opening)}'),
                      Wrap(
                        spacing: 16,
                        children: [
                          Text('流入 ¥${yuan(m.inflow)}'),
                          Text('流出 ¥${yuan(m.outflow)}'),
                        ],
                      ),
                      Text(
                        '推算期末 ¥${yuan(m.closing)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Divider(),
                      if (m.lines.isEmpty) const Text('本月暂无关联流水'),
                    ],
                  );
                }
                final line = m.lines[i - 1];
                return ListTile(
                  title: Text(line.title),
                  subtitle: Text(isoDay(line.date)),
                  trailing: Text(
                    '${line.amount > 0 ? "+" : ""}${yuan(line.amount)}',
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

class Forecast {
  Forecast(Book book, DateTime today, int days) {
    opening = book.balance(FinanceKind.asset);
    final end = day(today, days);
    for (var p in book.positions.where((p) => p.active)) {
      while (p.date.isBefore(end)) {
        events.add(p);
        if (p.kind != FinanceKind.subscription) break;
        p = p.renew();
      }
    }
    events.sort((a, b) => a.date.compareTo(b.date));
    closing = opening;
    for (final p in events) {
      closing -= p.outstanding;
      if (closing < 0) gap ??= p.date.isBefore(today) ? today : p.date;
    }
  }
  final events = <Position>[];
  late int opening, closing;
  DateTime? gap;
}

Future<void> showForecast(BuildContext context, Book book) {
  int days = 30;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        final f = Forecast(book, day(DateTime.now()), days);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .72,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              children: [
                Text('已知到期支出', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 30, label: Text('30 天')),
                    ButtonSegment(value: 90, label: Text('90 天')),
                  ],
                  selected: {days},
                  onSelectionChanged: (v) => refresh(() => days = v.first),
                ),
                const SizedBox(height: 12),
                Text('登记资产 ¥${yuan(f.opening)} · 含逾期款项'),
                Text(
                  '扣除后余额 ¥${yuan(f.closing)}',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                if (f.gap != null)
                  Text(
                    '首个缺口日 ${isoDay(f.gap!)}',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                const Divider(),
                if (f.events.isEmpty) const Text('暂无到期信用卡和订阅'),
                for (final p in f.events)
                  ListTile(
                    title: Text(p.name),
                    subtitle: Text('${isoDay(p.date)} · ${p.kind.label}'),
                    trailing: Text('¥${yuan(p.outstanding)}'),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<Book?> transferSheet(BuildContext context, Book book) {
  final accounts = book.positions
      .where((p) => p.kind == FinanceKind.asset)
      .toList();
  Position? from, to;
  String amount = '', fee = '', error = '';
  return showModalBottomSheet<Book>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        Book? preview;
        if (from != null && to != null && amount.isNotEmpty) {
          try {
            preview = book.transfer(
              from!,
              to!,
              parseCents(amount),
              day(DateTime.now()),
              fee:
                  fee.trim().isEmpty ||
                      RegExp(r'^0(?:\.0{1,2})?$').hasMatch(fee.trim())
                  ? 0
                  : parseCents(fee),
            );
            error = '';
          } on FormatException catch (e) {
            error = e.message;
          }
        } else {
          error = '';
        }
        return SafeArea(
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
                Text('记录账户转账', style: Theme.of(ctx).textTheme.titleLarge),
                for (final debit in [true, false])
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: DropdownButtonFormField<Position>(
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: debit ? '转出账户' : '转入账户',
                      ),
                      items: [
                        for (final p in accounts)
                          DropdownMenuItem(
                            value: p,
                            child: Text(
                              '${p.name} · ¥${yuan(p.cents)}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (p) => refresh(() {
                        if (debit) {
                          from = p;
                        } else {
                          to = p;
                        }
                      }),
                    ),
                  ),
                for (final principal in [true, false])
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: principal ? '到账金额（元）' : '转出手续费（元，可选）',
                      ),
                      onChanged: (v) => refresh(() {
                        if (principal) {
                          amount = v;
                        } else {
                          fee = v;
                        }
                      }),
                    ),
                  ),
                const SizedBox(height: 12),
                if (error.isNotEmpty)
                  Text(
                    error,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                if (preview != null)
                  Text(
                    '转出后 ¥${yuan(preview.history.first.debited!.cents)} · 转入后 ¥${yuan(preview.history.first.after.cents)}',
                  ),
                FilledButton.icon(
                  onPressed: preview == null
                      ? null
                      : () => Navigator.pop(ctx, preview),
                  icon: const Icon(LucideIcons.check),
                  label: const Text('确认记录'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
