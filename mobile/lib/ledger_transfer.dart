part of 'ledger.dart';

Future<String?> passwordDialog(
  BuildContext context,
  String title, {
  bool create = false,
}) {
  String first = '', second = '';
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (_, refresh) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final confirm in [false, if (create) true])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    onChanged: (value) {
                      if (confirm) {
                        second = value;
                      } else {
                        first = value;
                      }
                    },
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: confirm ? '确认密码' : '密码',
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
              if (first.trim().length < 10 || create && first != second) {
                refresh(() => error = '请检查密码长度和输入');
                return;
              }
              Navigator.pop(ctx, first);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    ),
  );
}

Future<MailLogin?> mailboxDialog(
  BuildContext context, {
  bool background = false,
}) async {
  const servers = mailServers;
  String selected = servers.values.first, custom = '', user = '', pass = '';
  var passwordVersion = 0;
  String? target() => selected.isEmpty ? imapHost(custom) : selected;
  void resetPassword() {
    pass = '';
    passwordVersion++;
  }

  Future<void> submit(BuildContext ctx) async {
    final host = target();
    if (host == null || !validMailbox(user) || pass.trim().isEmpty) return;
    final credentials = (host, user, pass);
    if (selected.isEmpty) {
      final approved = await showDialog<bool>(
        context: ctx,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: const Text('核对 IMAP 服务器'),
          content: Text('将向 $host（TLS 993）提交 $user 的授权码并只读访问收件箱。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('返回修改'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialog, true),
              icon: const Icon(LucideIcons.check),
              label: const Text('确认连接'),
            ),
          ],
        ),
      );
      if (approved != true || !ctx.mounted) return;
    }
    Navigator.pop(ctx, credentials);
  }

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
                decoration: const InputDecoration(labelText: '邮件服务'),
                initialValue: selected,
                isExpanded: true,
                items: [
                  for (final s in servers.entries)
                    DropdownMenuItem(value: s.value, child: Text(s.key)),
                  const DropdownMenuItem(value: '', child: Text('自定义 IMAP')),
                ],
                onChanged: (v) => refresh(() {
                  if (selected == v) return;
                  selected = v!;
                  custom = '';
                  resetPassword();
                }),
              ),
              if (selected.isEmpty)
                TextField(
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: 'IMAP 主机名',
                    hintText: 'imap.example.com',
                    helperText: 'TLS · 993',
                    errorMaxLines: 2,
                    errorText: custom.trim().toLowerCase() == microsoftImapHost
                        ? '请使用 Microsoft 登录'
                        : custom.isNotEmpty && target() == null
                        ? '仅填写主机名，不含协议、端口或路径'
                        : null,
                  ),
                  onChanged: (v) => refresh(() {
                    custom = v;
                    resetPassword();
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
                key: ValueKey(passwordVersion),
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
            onPressed:
                !validMailbox(user) || pass.trim().isEmpty || target() == null
                ? null
                : () => submit(ctx),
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
                          ('消费标记与家庭预算', merge.annotations),
                          ('多币种与目标', merge.planCount),
                          ('持仓与贷款', merge.contractCount),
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
    this.onIgnore,
    this.address,
    this.budgets = const {},
  });
  final Book data;
  final ImportPlan plan;
  final Future<void> Function(ImportPlan)? onIgnore;
  final String? address;
  final Map<String, int> budgets;
  @override
  State<ImportReview> createState() => _ImportReviewState();
}

class _ImportReviewState extends State<ImportReview> {
  late final review = Reconciliation(widget.data, widget.plan.rows);
  late final records = review.candidates;
  late final skipped = [...review.conflicts, ...widget.plan.skipped];
  late final disputedCards = [
    for (final c in widget.plan.positions)
      if (widget.data.positions.any(
        (old) => old.id == c.id && (old.date != c.date || old.cents != c.cents),
      ))
        c,
  ];
  final links = <String, Bill>{};
  late final incoming = {
    for (final p in widget.plan.positions)
      if (!widget.data.positions.any((old) => old.id == p.id)) p.id: p,
  };
  late final included = incoming.keys.toSet();
  final selected = <String>{};
  late Set<String> possible;
  final search = TextEditingController();
  ReviewKind kind = ReviewKind.all;
  bool ignoring = false;
  @override
  void initState() {
    super.initState();
    links.addAll(review.requiredLinks);
    updateDuplicates();
    selected.addAll(
      records.map((e) => e.id).where((id) => !possible.contains(id)),
    );
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void resetFilter() => setState(() {
    kind = ReviewKind.all;
    search.clear();
  });

  void updateDuplicates() {
    possible = duplicateBills(widget.data.items, records);
    for (final b in records) {
      if (review.matches(b).isNotEmpty) possible.add(b.id);
    }
  }

  Future<void> match(Bill invoice) async {
    final list = review.matches(invoice);
    final target = await showModalBottomSheet<Bill>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemCount: list.length + 2,
          itemBuilder: (_, i) {
            if (i == 0) {
              return Text(
                '票号 ${invoice.voucher!.number} · ¥${yuan(-invoice.cents)}',
                style: Theme.of(ctx).textTheme.titleMedium,
              );
            }
            if (i == 1) {
              return ListTile(
                enabled: !review.requiredLinks.containsKey(invoice.id),
                title: Text(
                  review.requiredLinks.containsKey(invoice.id)
                      ? '补回原支出的发票信息'
                      : '另记一笔支出',
                ),
                leading: const Icon(LucideIcons.plus),
                onTap: () => Navigator.pop(ctx, invoice),
              );
            }
            final row = list[i - 2];
            return ListTile(
              enabled: links[invoice.id] == row || !links.containsValue(row),
              title: Text(row.note.isEmpty ? row.category : row.note),
              subtitle: Text('${isoDay(row.date)} · ${row.category}'),
              trailing: const Icon(LucideIcons.link),
              onTap: () => Navigator.pop(ctx, row),
            );
          },
        ),
      ),
    );
    if (target == null || !mounted) return;
    setState(() {
      if (target == invoice) {
        links.remove(invoice.id);
      } else {
        links[invoice.id] = target;
      }
      selected.add(invoice.id);
    });
  }

  Future<void> compare(Bill bill) async {
    final matches = [
      for (final b in review.matches(bill)) ('已入账', b),
      for (final b in records)
        if (b.id != bill.id && b.date == bill.date && b.cents == bill.cents)
          ('本次导入', b),
    ];
    final keep = await showModalBottomSheet<Object>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .65,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            itemCount: matches.length + 2,
            itemBuilder: (_, i) {
              if (i == 0) {
                return Text(
                  '${isoDay(bill.date)} · ¥${yuan(bill.cents)}',
                  style: Theme.of(ctx).textTheme.titleMedium,
                );
              }
              final (source, row) = i == 1 ? ('当前记录', bill) : matches[i - 2];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('$source · ${row.category} · ${isoDay(row.date)}'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row.note.isEmpty ? '无备注' : row.note),
                    if (row.reference != null) Text('流水号 ${row.reference}'),
                  ],
                ),
                trailing: i == 1
                    ? TextButton(
                        onPressed: () =>
                            Navigator.pop(ctx, !selected.contains(bill.id)),
                        child: Text(
                          selected.contains(bill.id) ? '取消勾选' : '仍要勾选',
                        ),
                      )
                    : source == '已入账'
                    ? IconButton(
                        tooltip: '关联已有流水',
                        icon: const Icon(LucideIcons.link),
                        onPressed: links.containsValue(row)
                            ? null
                            : () => Navigator.pop(ctx, row),
                      )
                    : null,
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || keep == null) return;
    setState(() {
      links.remove(bill.id);
      if (keep is Bill) {
        links[bill.id] = keep;
        selected.add(bill.id);
      } else if (keep == true) {
        selected.add(bill.id);
      } else {
        selected.remove(bill.id);
      }
    });
  }

  Future<void> ignore(List<Bill> bills, List<Position> cards) async {
    final count = bills.length + cards.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('忽略选中的 $count 项？'),
        content: const Text('这些记录将从待核对列表移除。账本和邮箱原件保持不变。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认忽略'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => ignoring = true);
    try {
      await widget.onIgnore!(ImportPlan(bills, [], cards));
      if (!mounted) return;
      setState(() {
        final ids = bills.map((b) => b.id).toSet();
        records.removeWhere((b) => ids.contains(b.id));
        review.disputed.removeWhere((b) => ids.contains(b.id));
        disputedCards.removeWhere(cards.contains);
        links.removeWhere((id, _) => ids.contains(id));
        updateDuplicates();
        selected.removeAll(ids);
        for (final c in cards) {
          incoming.remove(c.id);
          included.remove(c.id);
        }
      });
      if (records.isEmpty &&
          incoming.isEmpty &&
          review.disputed.isEmpty &&
          disputedCards.isEmpty) {
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('忽略失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => ignoring = false);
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
      links.remove(bill.id);
      if (result.cents == 0) {
        records.removeAt(i);
        selected.remove(bill.id);
        updateDuplicates();
        return;
      }
      final changed = result.date != bill.date || result.cents != bill.cents;
      if (changed) {
        // Re-evaluate the edited row after the unchanged candidates.
        records.removeAt(i);
        records.add(result);
      } else {
        records[i] = result;
      }
      updateDuplicates();
      if (possible.contains(result.id)) selected.remove(result.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final filter = ReviewFilter(kind, search.text);
    final cards = incoming.values.where(filter.card).toList();
    final visible = records.indexed
        .where((e) => filter.bill(e.$2, possible.contains(e.$2.id)))
        .toList();
    final additions = cards.where((p) => included.contains(p.id)).toList();
    final add = visible
        .map((e) => e.$2)
        .where((e) => selected.contains(e.id))
        .toList();
    final count = visible.length + cards.length;
    final picked = add.length + additions.length;
    final duplicates = visible.where((e) => possible.contains(e.$2.id)).length;
    final linked = add.where((b) => links.containsKey(b.id)).length;
    final totals = Totals(add.where((b) => !links.containsKey(b.id)));
    final excluded = review.repeated;
    final limits = {...widget.budgets, ...widget.data.budgets};
    final newLimits = limits.length - widget.data.budgets.length;
    return Scaffold(
      appBar: AppBar(
        title: widget.address == null
            ? const Text('导入核对')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('导入核对'),
                  Text(
                    widget.address!,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
        actions: [
          if (widget.onIgnore != null)
            IconButton(
              tooltip: '忽略所选',
              onPressed: ignoring || add.isEmpty && additions.isEmpty
                  ? null
                  : () => ignore(add, additions),
              icon: const Icon(LucideIcons.listMinus),
            ),
        ],
      ),
      body: ignoring
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: search,
                                textInputAction: TextInputAction.search,
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  hintText: '商户、日期、¥金额',
                                  isDense: true,
                                  prefixIcon: const Icon(
                                    LucideIcons.search,
                                    size: 18,
                                  ),
                                  suffixIcon: search.text.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: '清除搜索',
                                          icon: const Icon(
                                            LucideIcons.x,
                                            size: 18,
                                          ),
                                          onPressed: () =>
                                              setState(search.clear),
                                        ),
                                ),
                              ),
                            ),
                            PopupMenuButton<ReviewKind>(
                              tooltip: '筛选账单',
                              initialValue: kind,
                              onSelected: (v) => setState(() => kind = v),
                              itemBuilder: (_) => [
                                for (final option in ReviewKind.values)
                                  CheckedPopupMenuItem(
                                    value: option,
                                    checked: option == kind,
                                    child: Text(option.label),
                                  ),
                              ],
                              icon: Icon(
                                LucideIcons.listFilter,
                                color: kind == ReviewKind.all
                                    ? null
                                    : Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${kind.label} · 已选 $picked / $count',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                            if (filter.active)
                              TextButton(
                                onPressed: resetFilter,
                                child: const Text('重置'),
                              ),
                            PopupMenuButton<String>(
                              tooltip: '批量选择',
                              enabled: count > 0,
                              icon: const Icon(LucideIcons.listChecks),
                              onSelected: (v) => setState(() {
                                for (final (_, bill) in visible) {
                                  if (v == 'all') {
                                    selected.add(bill.id);
                                  } else if (v == 'none' ||
                                      possible.contains(bill.id)) {
                                    selected.remove(bill.id);
                                    if (!review.requiredLinks.containsKey(
                                      bill.id,
                                    )) {
                                      links.remove(bill.id);
                                    }
                                  }
                                }
                                if (v == 'all') {
                                  included.addAll(cards.map((c) => c.id));
                                }
                                if (v == 'none') {
                                  included.removeAll(cards.map((c) => c.id));
                                }
                              }),
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'all',
                                  child: Text('全选当前结果'),
                                ),
                                PopupMenuItem(
                                  value: 'duplicates',
                                  enabled: duplicates > 0,
                                  child: Text('排除重复 · $duplicates 笔'),
                                ),
                                const PopupMenuItem(
                                  value: 'none',
                                  child: Text('全不选'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        Expanded(
                          child: CustomScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            slivers: [
                              SliverToBoxAdapter(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Wrap(
                                      spacing: 18,
                                      children: [
                                        Text('收入 ¥${yuan(totals.received)}'),
                                        Text('支出 ¥${yuan(totals.spent)}'),
                                        if (additions.isNotEmpty)
                                          Text(
                                            '待还 ¥${yuan(additions.fold<int>(0, (n, p) => n + p.outstanding))}',
                                          ),
                                      ],
                                    ),
                                    if (excluded > 0) Text('确定重复 $excluded 笔'),
                                    if (widget.budgets.isNotEmpty)
                                      Text(
                                        '新增预算 $newLimits 个月 · 保留原预算 ${widget.budgets.length - newLimits} 个月',
                                      ),
                                    if (linked > 0) Text('关联已有流水 $linked 笔'),
                                    for (final c in disputedCards)
                                      Text(
                                        '${c.name} · ${isoDay(c.date)} · ¥${yuan(c.cents)} · 信用卡编号冲突',
                                      ),
                                    if (widget.onIgnore != null &&
                                        (review.disputed.isNotEmpty ||
                                            disputedCards.isNotEmpty) &&
                                        !filter.active)
                                      TextButton.icon(
                                        icon: const Icon(LucideIcons.listMinus),
                                        label: Text(
                                          '忽略冲突记录 · ${review.disputed.length + disputedCards.length} 项',
                                        ),
                                        onPressed: () => ignore(
                                          [...review.disputed],
                                          [...disputedCards],
                                        ),
                                      ),
                                    if (skipped.isNotEmpty)
                                      TextButton(
                                        onPressed: () => showDialog<void>(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: const Text('跳过记录'),
                                            content: SizedBox(
                                              width: 420,
                                              child: ListView.builder(
                                                shrinkWrap: true,
                                                itemCount: skipped.length,
                                                itemBuilder: (_, i) =>
                                                    Text(skipped[i]),
                                              ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx),
                                                child: const Text('关闭'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        child: Text(
                                          '跳过 ${skipped.length} 行 · 查看原因',
                                        ),
                                      ),
                                    const Divider(),
                                    if (count == 0)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 16,
                                        ),
                                        child: Center(
                                          child: Text(
                                            filter.active
                                                ? '没有匹配的记录'
                                                : '没有可导入的记录',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              SliverList.builder(
                                itemCount: count,
                                itemBuilder: (_, index) {
                                  if (index < cards.length) {
                                    final p = cards[index];
                                    return CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      controlAffinity:
                                          ListTileControlAffinity.leading,
                                      value: included.contains(p.id),
                                      onChanged: (v) => setState(() {
                                        if (v == true) {
                                          included.add(p.id);
                                        } else {
                                          included.remove(p.id);
                                        }
                                      }),
                                      title: Text(
                                        '${p.kind.label} · ${p.name}',
                                      ),
                                      subtitle: Text(
                                        '${isoDay(p.date)} · ¥${yuan(p.outstanding)}',
                                      ),
                                    );
                                  }
                                  final (i, bill) =
                                      visible[index - cards.length];
                                  final duplicate = possible.contains(bill.id);
                                  return ListTile(
                                    key: ValueKey(bill.id),
                                    contentPadding: EdgeInsets.zero,
                                    leading: Checkbox(
                                      value: selected.contains(bill.id),
                                      onChanged: (v) => setState(() {
                                        if (v == true) {
                                          selected.add(bill.id);
                                        } else {
                                          selected.remove(bill.id);
                                          if (!review.requiredLinks.containsKey(
                                            bill.id,
                                          )) {
                                            links.remove(bill.id);
                                          }
                                        }
                                      }),
                                    ),
                                    title: Text(
                                      '${bill.category}  ${yuan(bill.cents)} 元',
                                    ),
                                    subtitle: Text(
                                      '${links.containsKey(bill.id)
                                          ? "已关联 · "
                                          : duplicate
                                          ? "疑似重复 · "
                                          : ""}${isoDay(bill.date)}  ${bill.note}${bill.reference == null ? "" : " · ${bill.reference}"}',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: bill.voucher != null
                                        ? IconButton(
                                            tooltip: '匹配发票',
                                            icon: const Icon(LucideIcons.link),
                                            onPressed: () => match(bill),
                                          )
                                        : duplicate
                                        ? IconButton(
                                            tooltip: '对照重复记录',
                                            icon: Icon(
                                              LucideIcons.copyCheck,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                            onPressed: () => compare(bill),
                                          )
                                        : const Icon(
                                            LucideIcons.pencil,
                                            size: 16,
                                          ),
                                    onTap: () => bill.voucher != null
                                        ? match(bill)
                                        : edit(i),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        FilledButton.icon(
                          onPressed:
                              add.isEmpty && additions.isEmpty && newLimits == 0
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  review.apply(add, links, additions, limits),
                                ),
                          icon: const Icon(LucideIcons.check),
                          label: Text(
                            '确认导入 ${add.length + additions.length} 笔',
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
