import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'ledger_data.dart';
import 'family_page.dart';
import 'personal_storage.dart';
import 'vault.dart';

class HouseholdPage extends StatefulWidget {
  const HouseholdPage({
    super.key,
    required this.data,
    required this.month,
    required this.save,
    this.store,
    this.vault,
    this.onShared,
  });
  final Book data;
  final DateTime month;
  final Future<bool> Function(Book) save;
  final PersonalStorage? store;
  final Vault? vault;
  final ValueChanged<Book>? onShared;
  @override
  State<HouseholdPage> createState() => _HouseholdPageState();
}

class _HouseholdPageState extends State<HouseholdPage> {
  late Book data = widget.data;
  late final key = Book.key(widget.month);
  Household? get family => data.households[key];
  bool busy = false;
  Future<void> persist(Household? family) async {
    if (busy) return;
    final entries = {...data.households}..remove(key);
    if (family != null) entries[key] = family;
    final next = data.copy(households: entries);
    setState(() => busy = true);
    try {
      if (await widget.save(next) && mounted) setState(() => data = next);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> configure() async {
    final previous =
        data.households[Book.key(
          DateTime(widget.month.year, widget.month.month - 1),
        )];
    final initial = family ?? previous;
    var members = initial?.members.join('、') ?? '',
        amount = initial == null ? '' : yuan(initial.budget);
    String? error;
    final next = await showModalBottomSheet<Household>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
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
                Text('$key 家庭预算', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: members,
                  decoration: const InputDecoration(labelText: '成员（用逗号分隔）'),
                  onChanged: (s) => members = s,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: '共同预算（元）'),
                  onChanged: (s) => amount = s,
                ),
                const SizedBox(height: 12),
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
                      final names = members
                          .split(RegExp('[、,，]'))
                          .map((n) => n.trim())
                          .toList();
                      Navigator.pop(
                        ctx,
                        Household(
                          names,
                          parseCents(amount),
                          family?.payers ?? {},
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
    if (next != null && mounted) await persist(next);
  }

  Future<void> clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清除 $key 家庭预算和分摊？'),
        content: const Text('原始收支与账户余额会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await persist(null);
  }

  @override
  Widget build(BuildContext context) {
    final f = family;
    final rows = data
        .month(widget.month)
        .where((b) => b.cents < 0 && !data.linked(b.id))
        .toList();
    final amounts = f?.amounts(rows);
    final spent = amounts?.values.fold<int>(0, (n, a) => n + a.paid) ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('家庭预算'),
        actions: [
          if (widget.store != null)
            IconButton(
              tooltip: '家庭共享',
              icon: const Icon(LucideIcons.share2),
              onPressed: busy
                  ? null
                  : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FamilyPage(
                          book: data,
                          month: key,
                          store: widget.store!,
                          vault: widget.vault,
                          onApplied: (next) {
                            if (mounted) setState(() => data = next);
                            widget.onShared?.call(next);
                          },
                        ),
                      ),
                    ),
            ),
          if (f != null)
            IconButton(
              tooltip: '清除本月分摊',
              onPressed: busy ? null : clear,
              icon: const Icon(LucideIcons.trash2),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              itemCount: f == null ? 1 : rows.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (busy) const LinearProgressIndicator(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '$key · ${f == null ? "设置家庭预算" : "预算 ¥${yuan(f.budget)}"}',
                        ),
                        subtitle: f == null
                            ? null
                            : Text(
                                '共同支出 ¥${yuan(spent)} · ${spent > f.budget ? "超出" : "剩余"} ¥${yuan((f.budget - spent).abs())}',
                              ),
                        onTap: busy ? null : configure,
                        trailing: const Icon(LucideIcons.pencil),
                      ),
                      if (f != null) ...[
                        LinearProgressIndicator(
                          value: (spent / f.budget).clamp(0, 1),
                        ),
                        for (final e in amounts!.entries)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(e.key),
                            subtitle: Text(
                              '已付 ¥${yuan(e.value.paid)} · 均摊 ¥${yuan(e.value.share)}\n${e.value.paid >= e.value.share ? "应收" : "应付"} ¥${yuan((e.value.paid - e.value.share).abs())}',
                            ),
                          ),
                        const Divider(),
                        Text(
                          '本月支出 · 已分摊 ${f.payers.length} 笔',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (rows.isEmpty) const Text('暂无可分摊支出'),
                      ],
                    ],
                  );
                }
                final b = rows[index - 1], payer = f!.payers[b.id];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(b.note.isEmpty ? b.category : b.note),
                  subtitle: Text(
                    '${isoDay(b.date)} · ¥${yuan(-b.netCents)}\n${payer == null ? "未分摊" : "付款人 · $payer"}',
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: '指定付款人',
                    enabled: !busy,
                    icon: const Icon(LucideIcons.userRoundPlus),
                    onSelected: (s) =>
                        persist(f.assign(b.id, s.isEmpty ? null : s)),
                    itemBuilder: (_) => [
                      for (final n in f.members)
                        CheckedPopupMenuItem(
                          value: n,
                          checked: n == payer,
                          child: Text(n),
                        ),
                      if (payer != null)
                        const PopupMenuItem(value: '', child: Text('取消分摊')),
                    ],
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
