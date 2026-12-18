import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'itinerary.dart';
import 'flight_link.dart';
import 'itinerary_page.dart';
import 'mail_sync.dart';
import 'mail_trips.dart';
import 'memory_store.dart';

typedef TripEdit = Future<void> Function(MailTrips);

class MailTripPage extends StatefulWidget {
  const MailTripPage({
    super.key,
    required this.account,
    this.store,
    this.accounts = mailAccounts,
    this.change = changeTripRule,
  });
  final int account;
  final MemoryStore? store;
  final Future<List<MailAccount>> Function() accounts;
  final Future<void> Function(int, TripEdit) change;
  @override
  State<MailTripPage> createState() => _MailTripPageState();
}

class _MailTripPageState extends State<MailTripPage> {
  late final store = widget.store ?? itineraryStore();
  MailTrips? queue;
  bool busy = false;
  String? error;
  int token = 0;

  @override
  void initState() {
    super.initState();
    syncChanged.addListener(load);
    load();
  }

  @override
  void dispose() {
    syncChanged.removeListener(load);
    super.dispose();
  }

  Future<MailTrips> read() async {
    final account = (await widget.accounts())
        .where((a) => a.id == widget.account)
        .firstOrNull
        ?.progress;
    if (account == null ||
        account.paused ||
        !account.inbox.enabled ||
        !account.trips.enabled) {
      throw const FormatException('邮箱或行程规则已停用');
    }
    return account.trips;
  }

  Future<void> load() async {
    final rev = ++token;
    try {
      final result = await read();
      if (mounted && token == rev) {
        setState(() {
          queue = result;
          error = null;
        });
      }
    } catch (e) {
      if (mounted && token == rev) {
        setState(() {
          queue = null;
          error = e is FormatException ? e.message : '订单读取失败';
        });
      }
    }
  }

  Future<bool> confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException ? e.message : '状态已变化或操作失败，请重新核对',
            ),
          ),
        );
      }
    } finally {
      if (mounted) await load();
      if (mounted) setState(() => busy = false);
    }
  }

  MailTrip current(MailTrips q, MailTrip old) {
    final item = q.rows[old.key];
    if (!q.enabled ||
        item == null ||
        item.message != old.message ||
        item.decision != old.decision) {
      throw const FormatException('邮件行程已变化');
    }
    return item;
  }

  Future<void> review(MailTrip item) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ItineraryPage(
          store: store,
          draft: item.draft,
          beforeImport: () async {
            current(await read(), item);
          },
          afterImport: () => widget.change(widget.account, (q) async {
            current(q, item).decision = TripDecision.reviewed;
          }),
        ),
      ),
    );
  }

  Future<void> toggleRail(bool value) async {
    if (!await confirm(
      value ? '提取火车票？' : '停止提取火车票？',
      value ? '下次同步将重新检查近期小邮件中的结构化订单，默认逐条核对。' : '火车票自动加入授权将清除，保留已有预览与行程。',
      value ? '开启提取' : '确认停止',
    )) {
      return;
    }
    await widget.change(widget.account, (q) async {
      if (!q.enabled) throw const FormatException('来源已变化');
      q.setRail(value);
    });
  }

  Future<void> authorize(
    String sender,
    bool enable, {
    bool rail = false,
  }) async {
    if (enable &&
        !await confirm(
          '自动加入后续订单？',
          '$sender\n\n该地址后续同步的已确认${rail ? "火车票" : "机票和酒店"}会加入本机日程。发件地址可能被冒用，请核对来源。改签、取消与冲突仍需手动核对。',
          '开启自动加入',
        )) {
      return;
    }
    await widget.change(widget.account, (q) async {
      if (!q.enabled ||
          enable &&
              !q.rows.values.any(
                (r) =>
                    r.sender == sender &&
                    (r.draft.kind == LegKind.rail) == rail,
              )) {
        throw const FormatException('来源已变化');
      }
      q.allow(sender, enable, rail: rail);
    });
  }

  Future<void> act(MailTrip item, String action) async {
    if (action == 'allow') {
      return authorize(
        item.sender,
        true,
        rail: item.draft.kind == LegKind.rail,
      );
    }
    if (action == 'undo' &&
        !await confirm(
          '撤销自动加入？',
          '${item.draft.fields['名称']}\n将移除本机行程、日程提醒和关联的航班监测，原始订单不变。',
          '撤销',
        )) {
      return;
    }
    await widget.change(widget.account, (q) async {
      final row = current(q, item);
      if (action == 'undo') {
        final removed = await q.undo(row, store);
        itineraryChanges.value++;
        if (removed != null && flightLink(removed) != null) {
          try {
            if (await detachFlight(
              DeviceMemoryStore.publicSources(),
              flightLink(removed)!,
            )) {
              await scheduleSources();
            }
          } catch (_) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('行程已撤销，请检查动态监测中的旧航班')),
              );
            }
          }
        }
      } else {
        row.decision = action == 'ignore'
            ? TripDecision.ignored
            : TripDecision.review;
      }
    });
  }

  Widget tile(MailTrip item) {
    final d = item.draft, f = d.fields;
    final allow =
        item.sender.isNotEmpty &&
        !queue!.authorized(item) &&
        (item.draft.kind != LegKind.rail || queue!.railEnabled);
    final waiting = item.decision == TripDecision.review;
    final undo = item.decision == TripDecision.added;
    final restore = item.decision == TripDecision.ignored;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        d.kind == LegKind.hotel ? LucideIcons.hotel : LucideIcons.plane,
      ),
      title: Text(
        '${f['名称']!.isEmpty ? d.kind.label : f['名称']} · ${item.decision.label}',
      ),
      subtitle: Text(
        [
          '${d.state.label} · ${f['订单号']}',
          if (f['开始']!.isNotEmpty) '${f['开始']} · ${f['开始时区']}',
          if (item.sender.isNotEmpty) item.sender,
          ?d.warning,
        ].join('\n'),
      ),
      onTap: busy
          ? null
          : waiting
          ? () => run(() => review(item))
          : undo
          ? () => run(() async {
              await Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ItineraryPage(store: store, openId: item.recordId),
                ),
              );
            })
          : null,
      trailing: !(allow || waiting || restore || undo)
          ? null
          : PopupMenuButton<String>(
              tooltip: '邮件行程操作',
              enabled: !busy,
              onSelected: (action) => run(() => act(item, action)),
              itemBuilder: (_) => [
                if (allow)
                  const PopupMenuItem(
                    value: 'allow',
                    child: Text('自动加入此地址的新订单'),
                  ),
                if (waiting)
                  const PopupMenuItem(value: 'ignore', child: Text('忽略')),
                if (restore)
                  const PopupMenuItem(value: 'restore', child: Text('恢复核对')),
                if (undo)
                  const PopupMenuItem(value: 'undo', child: Text('撤销自动加入')),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = queue;
    final items = q?.rows.values.toList().reversed.toList() ?? <MailTrip>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('邮件行程'),
        actions: [
          if (q != null && q.count < items.length)
            IconButton(
              tooltip: '清理处理历史',
              icon: const Icon(LucideIcons.trash2),
              onPressed: busy
                  ? null
                  : () => run(() async {
                      if (!await confirm(
                        '清理处理历史？',
                        '保留已保存的行程和待核对项。清理后将无法从这里撤销，重新收到的订单可能再次出现。',
                        '清理',
                      )) {
                        return;
                      }
                      await widget.change(widget.account, (latest) async {
                        if (latest.rows.length != q.rows.length ||
                            latest.rows.entries.any(
                              (e) =>
                                  q.rows[e.key]?.decision != e.value.decision,
                            )) {
                          throw const FormatException('队列已更新，请重新核对');
                        }
                        latest.clearHistory();
                      });
                    }),
            ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: busy ? null : load,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              children: [
                if (q == null && error == null) const LinearProgressIndicator(),
                if (error != null) Text(error!),
                if (q != null) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('提取火车票'),
                    value: q.railEnabled,
                    onChanged: busy ? null : (v) => run(() => toggleRail(v)),
                  ),
                  for (final sender in q.railSenders)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(sender),
                      subtitle: const Text('自动加入火车票'),
                      value: true,
                      onChanged: busy
                          ? null
                          : (_) =>
                                run(() => authorize(sender, false, rail: true)),
                    ),
                  if (q.retry)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('行程同步中断'),
                      trailing: IconButton(
                        tooltip: '重试加入行程',
                        icon: const Icon(LucideIcons.refreshCcw),
                        onPressed: busy
                            ? null
                            : () => run(() async {
                                await syncMail(
                                  id: widget.account,
                                  tripStore: store,
                                );
                              }),
                      ),
                    ),
                  if (q.full) const Text('已达 200 条上限，请核对后清理处理历史'),
                  for (final sender in q.senders)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(sender),
                      subtitle: const Text('自动加入机票和酒店'),
                      value: true,
                      onChanged: busy
                          ? null
                          : (_) => run(() => authorize(sender, false)),
                    ),
                  if (items.isEmpty) const ListTile(title: Text('暂无行程订单')),
                  if (q.count > 0)
                    Text(
                      '待核对 · ${q.count}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  for (final row in items.where((r) => r.pending)) tile(row),
                  if (q.count < items.length)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('处理历史 · ${items.length - q.count}'),
                      children: [
                        for (final row in items.where((r) => !r.pending))
                          tile(row),
                      ],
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
