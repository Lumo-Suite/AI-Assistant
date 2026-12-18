import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'knowledge.dart';
import 'airfare.dart';
import 'actions.dart';
import 'mail_sync.dart';
import 'memory_store.dart';
import 'source_reader.dart';
import 'source_watch.dart';

String _time(DateTime t) => t.toLocal().toString().substring(0, 16);

class SourcePage extends StatefulWidget {
  const SourcePage({
    super.key,
    this.store,
    this.client,
    this.schedule,
    this.initial,
  });
  final Topic? initial;
  final MemoryStore? store;
  final http.Client Function()? client;
  final Future<void> Function()? schedule;
  @override
  State<SourcePage> createState() => _SourcePageState();
}

class _SourcePageState extends State<SourcePage> {
  late final db = widget.store ?? DeviceMemoryStore.publicSources();
  Map<Memory, SourceWatch> rows = {};
  bool busy = false;
  String? error;
  late Topic? filter = widget.initial;
  late final AppLifecycleListener life;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onResume: () => refresh());
    refresh();
  }

  @override
  void dispose() {
    life.dispose();
    super.dispose();
  }

  Future<void> refresh([Future<void> Function()? action]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action?.call();
    } catch (e) {
      error = e is FormatException ? e.message : '操作未完成，请核对最新记录';
    } finally {
      try {
        final records = await db.read();
        rows = {for (final row in records) row: SourceWatch.from(row)};
      } catch (_) {
        error = '来源读取失败';
      }
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reschedule() async {
    try {
      await (widget.schedule ?? scheduleSources)();
    } catch (_) {
      error = '已保存，后台调度失败，请重试';
    }
  }

  Future<void> add({bool flight = false}) async {
    final w = await showDialog<SourceWatch>(
      context: context,
      builder: (_) => flight ? const _FareDialog() : const _NewWatch(),
    );
    if (!mounted || w == null) return;
    await refresh(() async {
      if (rows.values.any(
        (s) =>
            s.topic == w.topic &&
            s.url == w.url &&
            s.keywords.join(',') == w.keywords.join(','),
      )) {
        throw const FormatException('已添加此来源');
      }
      final client = widget.client?.call() ?? http.Client();
      try {
        await w.check(client, DateTime.now());
      } finally {
        client.close();
      }
      await db.write(null, w.save());
      filter = flight ? Topic.fare : null;
      await reschedule();
    });
  }

  Future<void> remove(Memory row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除来源及本机历史？'),
        content: Text(row.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton.icon(
            icon: const Icon(LucideIcons.trash2),
            onPressed: () => Navigator.pop(ctx, true),
            label: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await refresh(() async {
        await db.write(row, null);
        await reschedule();
      });
    }
  }

  Future<void> open(Bulletin b, Memory row, SourceWatch w) async {
    await refresh(() async {
      if (!await launchUrl(
        sourceUri(b.item.link),
        mode: LaunchMode.externalApplication,
      )) {
        throw const FormatException('无法打开原文');
      }
      if (b.unread) {
        b.unread = false;
        await db.write(row, w.save(row));
      }
    });
  }

  Future<void> changeTarget(Memory row, SourceWatch w) async {
    final route = w.fare!;
    String amount = route.target == null
        ? ''
        : euros(route.target!).substring(1);
    String? message;
    final next = await showDialog<FareRoute>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, redraw) => AlertDialog(
          title: const Text('修改目标价'),
          scrollable: true,
          content: TextFormField(
            initialValue: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '目标价（可选）',
              prefixText: '€ ',
              errorText: message,
            ),
            onChanged: (v) => amount = v,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.check),
              label: const Text('保存目标价'),
              onPressed: () {
                try {
                  final cents = amount.trim().isEmpty
                      ? null
                      : fareCents(amount);
                  Navigator.pop(
                    ctx,
                    FareRoute(route.from, route.to, route.date, cents),
                  );
                } on FormatException catch (e) {
                  redraw(() => message = e.message);
                }
              },
            ),
          ],
        ),
      ),
    );
    if (!mounted || next == null || next.target == route.target) return;
    await refresh(() async {
      final updated = SourceWatch.from(row)..fare = next;
      await db.write(row, updated.save(row));
    });
  }

  Widget tile(Memory row, SourceWatch w) => ExpansionTile(
    key: PageStorageKey(row.id),
    tilePadding: EdgeInsets.zero,
    title: Text(w.label),
    subtitle: Text(
      [
        '${w.topic.label} · ${w.paused ? "已暂停" : "未读 ${w.unread}"}',
        if (w.fare != null) w.fareStatus,
        if (w.city != null && w.history.isNotEmpty)
          '上次查询 · ${w.history.first.item.title}',
        if (w.airport != null) w.flightSummary(DateTime.now()),
        if (w.product case final offer?)
          '${w.url.host} · ${w.failure == null ? "" : "上次报价 "}${offer.label}',
        if (w.checked != null) '检查 ${_time(w.checked!)}',
        if (w.failure != null && (w.airport == null || w.report != null))
          w.failure!,
      ].join('\n'),
    ),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (w.product case final product?) ...[
        Text(product.name),
        if (product.sku.isNotEmpty) Text('SKU · ${product.sku}'),
        if (productComparisons(rows.values, w, DateTime.now()) case final offers
            when offers.length > 1)
          ExpansionTile(
            key: PageStorageKey('comparison-${row.id}'),
            tilePadding: EdgeInsets.zero,
            title: Text('24 小时内有货报价 · ${offers.length}'),
            children: [
              for (final offer in offers)
                ListTile(
                  title: Text(offer.product!.label),
                  subtitle: Text(
                    '${offer.url.host} · ${offer.product!.name}\n${_time(offer.success!)}',
                  ),
                  trailing: const Icon(LucideIcons.externalLink),
                  onTap: busy
                      ? null
                      : () => refresh(() async {
                          if (!await launchUrl(
                            offer.url,
                            mode: LaunchMode.externalApplication,
                          )) {
                            throw const FormatException('无法打开商品页面');
                          }
                        }),
                ),
            ],
          ),
      ],
      if (w.fare case final route?) ...[
        Text(
          'Ryanair · 单程参考价 · ${route.target == null ? "不限价格" : "目标 ${euros(route.target!)}"}',
        ),
        if (w.quote != null) Text('${w.quote!.times} · 各地当地时间'),
        TextButton.icon(
          icon: const Icon(LucideIcons.externalLink),
          label: const Text('前往航司核价'),
          onPressed: busy || route.expired(DateTime.now())
              ? null
              : () => refresh(() async {
                  if (!await launchUrl(
                    route.search,
                    mode: LaunchMode.externalApplication,
                  )) {
                    throw const FormatException('无法打开航司页面');
                  }
                }),
        ),
      ] else
        SelectableText(w.url.toString(), key: PageStorageKey('url-${row.id}')),
      if (w.keywords.isNotEmpty) Text(w.keywords.join(' · ')),
      if (w.success != null) Text('最近成功 · ${_time(w.success!)}'),
      Wrap(
        children: [
          if (w.fare case final route?) ...[
            IconButton(
              tooltip: '修改目标价',
              icon: const Icon(LucideIcons.target),
              onPressed: busy || route.expired(DateTime.now())
                  ? null
                  : () => changeTarget(row, w),
            ),
            if (w.quietUntil?.isAfter(DateTime.now()) == true)
              IconButton(
                tooltip: '恢复简报显示',
                icon: const Icon(LucideIcons.eye),
                onPressed: busy
                    ? null
                    : () => refresh(() async {
                        final updated = SourceWatch.from(row)
                          ..quietUntil = null;
                        await db.write(row, updated.save(row));
                      }),
              ),
          ],
          IconButton(
            tooltip: '立即检查',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed:
                busy ||
                    w.paused ||
                    w.fare?.expired(DateTime.now()) == true ||
                    w.airport?.active(DateTime.now()) == false
                ? null
                : () => refresh(() async {
                    await checkSources(
                      store: db,
                      id: row.id,
                      openClient: widget.client,
                    );
                  }),
          ),
          IconButton(
            tooltip: w.paused ? '恢复监测' : '暂停监测',
            icon: Icon(w.paused ? LucideIcons.play : LucideIcons.pause),
            onPressed: busy
                ? null
                : () => refresh(() async {
                    w.paused = !w.paused;
                    await db.write(row, w.save(row));
                    await reschedule();
                  }),
          ),
          IconButton(
            tooltip: '全部已读',
            icon: const Icon(LucideIcons.checkCheck),
            onPressed: busy || w.unread == 0
                ? null
                : () => refresh(() async {
                    for (final item in w.history) {
                      item.unread = false;
                    }
                    await db.write(row, w.save(row));
                  }),
          ),
          IconButton(
            tooltip: '删除来源',
            icon: const Icon(LucideIcons.trash2),
            onPressed: busy ? null : () => remove(row),
          ),
        ],
      ),
      if (w.history.isEmpty) const Text('暂无匹配动态'),
      for (final b in w.history)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            b.item.title,
            style: TextStyle(fontWeight: b.unread ? FontWeight.bold : null),
          ),
          subtitle: Text(
            [
              if (b.item.summary.isNotEmpty && b.item.summary != b.item.title)
                b.item.summary,
              if (b.item.published.isNotEmpty) '来源时间 · ${b.item.published}',
              '发现 · ${_time(b.found)}',
              sourceUri(b.item.link).host,
            ].join('\n'),
          ),
          trailing: const Icon(LucideIcons.externalLink, size: 18),
          onTap: busy || w.fare?.expired(DateTime.now()) == true
              ? null
              : () => open(b, row, w),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final visible = rows.entries.where(
      (e) => filter == null || e.value.topic == filter,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('动态监测'),
        actions: [
          IconButton(
            tooltip: '监测机票',
            icon: const Icon(LucideIcons.plane),
            onPressed: busy ? null : () => add(flight: true),
          ),
          IconButton(
            tooltip: '添加来源',
            onPressed: busy ? null : add,
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: RefreshIndicator(
              onRefresh: () => refresh(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final t in [null, ...Topic.values])
                        ChoiceChip(
                          label: Text(t?.label ?? '全部'),
                          selected: filter == t,
                          onSelected: (_) => setState(() => filter = t),
                        ),
                    ],
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(error!),
                      trailing: IconButton(
                        tooltip: '重试调度',
                        icon: const Icon(LucideIcons.refreshCw),
                        onPressed: busy ? null : () => refresh(reschedule),
                      ),
                    ),
                  if (!busy && visible.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: Text('暂无来源'),
                      ),
                    ),
                  for (final e in visible) tile(e.key, e.value),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NewWatch extends StatefulWidget {
  const _NewWatch();
  @override
  State<_NewWatch> createState() => _NewWatchState();
}

class _NewWatchState extends State<_NewWatch> {
  String label = '', url = '', keywords = '';
  String? error;
  Topic topic = Topic.industry;
  void submit() {
    try {
      Navigator.pop(
        context,
        SourceWatch.create(
          topic,
          label,
          url,
          topic == Topic.product ? '' : keywords,
        ),
      );
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('添加来源'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<Topic>(
          initialValue: topic,
          items: [
            for (final t in Topic.values.where(
              (t) => t != Topic.fare && t != Topic.flight && t != Topic.rental,
            ))
              DropdownMenuItem(value: t, child: Text(t.label)),
          ],
          onChanged: (v) => setState(() => topic = v!),
        ),
        TextField(
          decoration: InputDecoration(
            labelText: topic == Topic.product ? '比价组名称' : '名称',
          ),
          onChanged: (v) => label = v,
        ),
        TextField(
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: topic == Topic.product ? '公开商品页' : '公开订阅或网页',
            hintText: 'https://',
          ),
          onChanged: (v) => url = v,
        ),
        if (topic != Topic.product)
          TextField(
            decoration: const InputDecoration(
              labelText: '关键词（可选）',
              hintText: '新品，发布',
            ),
            onChanged: (v) => keywords = v,
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        icon: const Icon(LucideIcons.rss),
        onPressed: submit,
        label: const Text('订阅并定期检查'),
      ),
    ],
  );
}

class _FareDialog extends StatefulWidget {
  const _FareDialog();
  @override
  State<_FareDialog> createState() => _FareDialogState();
}

class _FareDialogState extends State<_FareDialog> {
  String from = '', to = '', target = '';
  String? error;
  DateTime date = DateTime.now().add(const Duration(days: 30));
  Future<void> pick() async {
    final now = DateTime.now();
    final chosen = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (mounted && chosen != null) setState(() => date = chosen);
  }

  void submit() {
    try {
      final route = FareRoute(
        from,
        to,
        isoDay(date),
        target.trim().isEmpty ? null : fareCents(target),
      );
      Navigator.pop(context, SourceWatch.airfare(route));
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Ryanair 单程机票'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: '出发机场', hintText: 'DUB'),
          onChanged: (v) => from = v,
        ),
        TextField(
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: '到达机场', hintText: 'STN'),
          onChanged: (v) => to = v,
        ),
        TextButton.icon(
          icon: const Icon(LucideIcons.calendarDays),
          label: Text(isoDay(date)),
          onPressed: pick,
        ),
        TextField(
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: '目标价（可选）',
            prefixText: '€ ',
          ),
          onChanged: (v) => target = v,
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        icon: const Icon(LucideIcons.bell),
        onPressed: submit,
        label: const Text('查询并监测'),
      ),
    ],
  );
}
