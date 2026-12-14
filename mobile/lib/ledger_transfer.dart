part of 'ledger.dart';

Future<String?> passwordDialog(
  BuildContext context,
  String title, {
  bool create = false,
}) async {
  final first = TextEditingController(), second = TextEditingController();
  String? error;
  final answer = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (_, refresh) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final field in [first, if (create) second])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: field,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: field == first ? '密码' : '确认密码',
                    ),
                  ),
                ),
              if (create) const Text('密码至少 10 位，遗失后无法找回。'),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (first.text.trim().length < 10 ||
                  create && first.text != second.text) {
                refresh(() => error = '请检查密码长度和输入');
                return;
              }
              Navigator.pop(ctx, first.text);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    ),
  );
  // Dialog controllers are owned by this invocation, not the ledger.
  await Future<void>.delayed(const Duration(milliseconds: 350));
  first.dispose();
  second.dispose();
  return answer;
}

Future<MailLogin?> mailboxDialog(
  BuildContext context, {
  bool background = false,
}) async {
  const servers = mailServers;
  String host = servers.values.first, user = '', pass = '';
  return showDialog<(String, String, String)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => AlertDialog(
        title: Text(background ? '开启邮箱后台同步' : '检查最近 50 封邮件'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (background)
                const Text('只读访问收件箱，首次检查最近 50 封。授权码和待核对记录加密保存在本机，账本锁定时仍可同步。'),
              DropdownButtonFormField<String>(
                initialValue: host,
                items: [
                  for (final s in servers.entries)
                    DropdownMenuItem(value: s.value, child: Text(s.key)),
                ],
                onChanged: (v) => refresh(() {
                  host = v!;
                }),
              ),
              const SizedBox(height: 10),
              TextField(
                onChanged: (s) => refresh(() => user = s.trim()),
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: '邮箱地址'),
              ),
              const SizedBox(height: 10),
              TextField(
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (s) => refresh(() => pass = s),
                decoration: const InputDecoration(labelText: '应用专用密码或授权码'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: !user.contains('@') || pass.isEmpty
                ? null
                : () => Navigator.pop(ctx, (host, user, pass)),
            icon: const Icon(LucideIcons.mail),
            label: Text(background ? '授权并开启' : '只读检查'),
          ),
        ],
      ),
    ),
  );
}

class BackupReview extends StatelessWidget {
  const BackupReview({super.key, required this.merge, required this.locked});
  final BackupMerge merge;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('合并备份')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      children: [
                        Text(
                          '新增 ${merge.added} 项',
                          style: theme.textTheme.titleLarge,
                        ),
                        for (final (label, count) in [
                          ('收支明细', merge.bills),
                          ('账单与资产', merge.holdings),
                          ('付款历史', merge.history),
                          ('月预算', merge.budgets),
                        ])
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text(label),
                            trailing: Text('$count'),
                          ),
                        const Divider(),
                        Text(
                          '相同 ${merge.identical} 项 · 冲突 ${merge.conflicts.length} 处',
                        ),
                        if (merge.skipped > 0)
                          Text(
                            '保留本机版本，跳过冲突及关联记录 ${merge.skipped} 项',
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            locked ? LucideIcons.lock : LucideIcons.lockOpen,
                          ),
                          title: Text(locked ? '本机账本已加密' : '合并后本机账本仍未加密'),
                        ),
                        if (merge.conflicts.isNotEmpty)
                          ...merge.conflicts
                              .take(30)
                              .map(
                                (s) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(s),
                                ),
                              ),
                        if (merge.conflicts.length > 30)
                          Text('另有 ${merge.conflicts.length - 30} 处冲突'),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: merge.added == 0
                        ? null
                        : () => Navigator.pop(context, merge.result),
                    icon: const Icon(LucideIcons.check),
                    label: Text(
                      merge.added == 0 ? '没有可合并的记录' : '确认合并 ${merge.added} 项',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ImportReview extends StatefulWidget {
  const ImportReview({
    super.key,
    required this.data,
    required this.plan,
    this.budgets = const {},
  });
  final Book data;
  final ImportPlan plan;
  final Map<String, int> budgets;
  @override
  State<ImportReview> createState() => _ImportReviewState();
}

class _ImportReviewState extends State<ImportReview> {
  late final existing = widget.data.items.map((e) => e.id).toSet();
  late final records = {
    for (final e in widget.plan.rows)
      if (!existing.contains(e.id)) e.id: e,
  }.values.toList();
  late final incoming = {
    for (final p in widget.plan.positions)
      if (!widget.data.positions.any((old) => old.id == p.id)) p.id: p,
  };
  late final included = incoming.keys.toSet();
  final selected = <String>{}, possible = <String>{};
  @override
  void initState() {
    super.initState();
    final seen = widget.data.items.map((e) => (e.date, e.cents)).toSet();
    for (final e in records) {
      if (seen.add((e.date, e.cents))) {
        selected.add(e.id);
      } else {
        possible.add(e.id);
      }
    }
  }

  Future<void> edit(int i) async {
    final bill = records[i];
    final result = await showModalBottomSheet<Bill>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => BillEditor(
        date: bill.date,
        bill: bill,
        budget: false,
        limit: null,
        query: '',
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (result.cents == 0) {
        records.removeAt(i);
        selected.remove(bill.id);
        return;
      }
      records[i] = result;
      if ([...widget.data.items, ...records].any(
        (e) =>
            e.id != result.id &&
            e.date == result.date &&
            e.cents == result.cents,
      )) {
        possible.add(result.id);
        selected.remove(result.id);
      } else {
        possible.remove(result.id);
        selected.add(result.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final additions = incoming.values
        .where((p) => included.contains(p.id))
        .toList();
    final add = records.where((e) => selected.contains(e.id)).toList();
    final totals = Totals(add);
    final excluded = widget.plan.rows
        .where((e) => existing.contains(e.id))
        .length;
    final limits = {...widget.budgets, ...widget.data.budgets};
    final newLimits = limits.length - widget.data.budgets.length;
    return Scaffold(
      appBar: AppBar(title: const Text('导入核对')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '收入 ¥${yuan(totals.received)}    支出 ¥${yuan(totals.spent)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (widget.budgets.isNotEmpty || excluded > 0)
                    Text(
                      '保留本机记录 $excluded 笔 · 新增预算 $newLimits 个月 · 保留原预算 ${widget.budgets.length - newLimits} 个月',
                    ),
                  if (widget.plan.skipped.isNotEmpty)
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('跳过记录'),
                          content: SingleChildScrollView(
                            child: Text(widget.plan.skipped.join('\n')),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('关闭'),
                            ),
                          ],
                        ),
                      ),
                      child: Text('跳过 ${widget.plan.skipped.length} 行 · 查看原因'),
                    ),
                  Row(
                    children: [
                      Expanded(child: Text('疑似重复 ${possible.length} 笔')),
                      TextButton(
                        onPressed: () => setState(() {
                          selected.clear();
                          selected.addAll(
                            records
                                .where((e) => !possible.contains(e.id))
                                .map((e) => e.id),
                          );
                        }),
                        child: const Text('排除重复'),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          selected.clear();
                          included.clear();
                        }),
                        child: const Text('全不选'),
                      ),
                    ],
                  ),
                  const Divider(),
                  Expanded(
                    child: ListView.builder(
                      itemCount: records.length + incoming.length,
                      itemBuilder: (_, index) {
                        if (index < incoming.length) {
                          final p = incoming.values.elementAt(index);
                          return CheckboxListTile(
                            value: included.contains(p.id),
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                included.add(p.id);
                              } else {
                                included.remove(p.id);
                              }
                            }),
                            title: Text('${p.kind.label} · ${p.name}'),
                            subtitle: Text(
                              '${isoDay(p.date)} · ¥${yuan(p.outstanding)}',
                            ),
                          );
                        }
                        final i = index - incoming.length;
                        final bill = records[i];
                        return ListTile(
                          leading: Checkbox(
                            value: selected.contains(bill.id),
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                selected.add(bill.id);
                              } else {
                                selected.remove(bill.id);
                              }
                            }),
                          ),
                          title: Text(
                            '${bill.category}  ${yuan(bill.cents)} 元',
                          ),
                          subtitle: Text(
                            '${possible.contains(bill.id) ? '疑似重复 · ' : ''}${isoDay(bill.date)}  ${bill.note}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(LucideIcons.pencil, size: 16),
                          onTap: () => edit(i),
                        );
                      },
                    ),
                  ),
                  FilledButton.icon(
                    onPressed:
                        add.isEmpty && additions.isEmpty && newLimits == 0
                        ? null
                        : () => Navigator.pop(
                            context,
                            Book(
                              [...add, ...widget.data.items],
                              limits,
                              [...widget.data.positions, ...additions],
                              widget.data.history,
                            ),
                          ),
                    icon: const Icon(LucideIcons.check),
                    label: Text('确认导入 ${add.length + additions.length} 笔'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
