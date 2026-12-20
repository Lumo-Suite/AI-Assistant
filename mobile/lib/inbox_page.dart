import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'inbox.dart';
import 'itinerary.dart';
import 'itinerary_page.dart';
import 'memory_store.dart';
import 'mail_sync.dart';
import 'mail_reply.dart';
import 'parcel_mail.dart';

class InboxPage extends StatefulWidget {
  const InboxPage({
    super.key,
    required this.accounts,
    this.load = mailAccounts,
    this.sync,
    this.save = saveInboxMessage,
    this.readOriginal,
    this.replyTarget = originalReplyTarget,
    this.compose,
    this.trips,
  });
  final List<MailAccount> accounts;
  final Future<List<MailAccount>> Function() load;
  final Future<bool> Function(int?)? sync;
  final Future<String> Function(int, String)? readOriginal;
  final Future<ReplyTarget> Function(int, String) replyTarget;
  final Future<bool> Function(Uri)? compose;
  final MemoryStore? trips;
  final Future<void> Function(int, InboxMessage, InboxMessage) save;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  late List<MailAccount> mailboxes = widget.accounts;
  late final AppLifecycleListener lifecycle;
  bool refreshing = false, readFailed = false;
  int revision = 0;
  int account = 0;
  MailGroup? group;
  bool pending = false, important = false;
  String query = '';

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: reload);
    syncChanged.addListener(reload);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    syncChanged.removeListener(reload);
    super.dispose();
  }

  Future<void> reload() async {
    final request = ++revision;
    try {
      final next = await widget.load();
      if (!mounted || request != revision) return;
      setState(() {
        mailboxes = next;
        readFailed = false;
      });
    } catch (_) {
      if (mounted && request == revision) setState(() => readFailed = true);
    }
  }

  Future<void> refreshInbox() async {
    if (refreshing) return;
    setState(() => refreshing = true);
    final id = account == 0 ? null : account;
    var ok = false;
    try {
      ok =
          await (widget.sync?.call(id) ??
              syncMail(force: true, id: id, inboxOnly: true));
    } catch (_) {
      // Reload peers even if one mailbox is unavailable.
    }
    if (!mounted) return;
    await reload();
    if (!mounted) return;
    setState(() => refreshing = false);
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('部分邮件未能同步，请检查网络和邮箱授权')));
    }
  }

  Future<void> edit(MailAccount a, InboxMessage m) async {
    final controller = TextEditingController(text: m.draft);
    bool follow = m.follow,
        replied = m.replied,
        priority = m.priority,
        busy = false;
    String? error;
    InboxMessage draft() => m.review(
      draft: controller.text,
      replied: replied,
      follow: follow,
      star: priority == m.priority ? m.star : priority,
    );
    Future<void> compose(BuildContext ctx, StateSetter refresh) async {
      if (busy) return;
      refresh(() {
        busy = true;
        error = null;
      });
      var saved = false;
      try {
        final next = draft();
        final target = await widget.replyTarget(a.id, m.key);
        final uri = target.compose(m.subject, next.draft);
        if (!ctx.mounted || ModalRoute.of(ctx)?.isCurrent != true) return;
        final approved = await showDialog<bool>(
          context: ctx,
          builder: (dialog) => AlertDialog(
            title: const Text('保存并打开系统邮箱？'),
            scrollable: true,
            content: SelectableText(
              [
                '原收件账号 · ${a.progress!.accountLabel}',
                if (target.from != target.to) '回复地址与发件人不同 · ${target.from}',
                '收件人 · ${target.to}',
                uri.queryParameters['subject']!,
                '',
                next.draft,
              ].join('\n'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                icon: const Icon(LucideIcons.externalLink),
                onPressed: () => Navigator.pop(dialog, true),
                label: const Text('打开邮箱'),
              ),
            ],
          ),
        );
        if (approved != true ||
            !ctx.mounted ||
            ModalRoute.of(ctx)?.isCurrent != true) {
          return;
        }
        await widget.save(a.id, m, next);
        saved = true;
        if (!mounted) return;
        setState(() => a.progress!.inbox.messages[m.key] = next);
        m = next;
        if (!ctx.mounted || ModalRoute.of(ctx)?.isCurrent != true) return;
        final open = widget.compose;
        final ok = await (open == null
            ? launchUrl(uri, mode: LaunchMode.externalApplication)
            : open(uri));
        if (!ok) throw const FormatException('未打开系统邮箱，草稿已保存');
        error = '草稿已保存，发送状态请在邮箱中确认';
      } on FormatException catch (e) {
        error = saved ? '未打开系统邮箱，草稿已保存' : e.message;
      } catch (_) {
        error = saved ? '未打开系统邮箱，草稿已保存' : '未打开系统邮箱，请检查网络和邮箱授权';
      } finally {
        if (ctx.mounted) refresh(() => busy = false);
      }
    }

    final updated = await showModalBottomSheet<InboxMessage>(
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(m.subject, style: Theme.of(ctx).textTheme.titleMedium),
                SelectableText(m.sender),
                Text('收件 · ${a.progress!.accountLabel}'),
                const Divider(),
                SelectableText(m.preview.isEmpty ? '暂无正文摘要' : m.preview),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(LucideIcons.calendarPlus),
                    label: const Text('从原文提取行程'),
                    onPressed: busy || a.progress!.paused
                        ? null
                        : () async {
                            refresh(() {
                              busy = true;
                              error = null;
                            });
                            try {
                              final source =
                                  '邮件 · ${a.progress!.login.$2} · ${m.key} · ${m.subject}';
                              final read = widget.readOriginal;
                              final drafts = read == null
                                  ? await originalOrders(a.id, m.key, source)
                                  : OrderDraft.parseAll(
                                      '${m.subject}\n${await read(a.id, m.key)}',
                                      source,
                                    );
                              if (!ctx.mounted ||
                                  !mounted ||
                                  ModalRoute.of(ctx)?.isCurrent != true) {
                                return;
                              }
                              await Navigator.push<void>(
                                ctx,
                                MaterialPageRoute(
                                  builder: (_) => ItineraryPage(
                                    store: widget.trips,
                                    draft: drafts.first,
                                    additional: drafts.skip(1).toList(),
                                  ),
                                ),
                              );
                            } catch (_) {
                              if (ctx.mounted) {
                                refresh(() => error = '邮件原文读取失败，请检查同步状态后重试');
                              }
                            } finally {
                              if (ctx.mounted) refresh(() => busy = false);
                            }
                          },
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(LucideIcons.package),
                    label: const Text('从原文登记物流'),
                    onPressed: busy || a.progress!.paused
                        ? null
                        : () async {
                            refresh(() {
                              busy = true;
                              error = null;
                            });
                            try {
                              final body =
                                  await (widget.readOriginal ?? originalMail)(
                                    a.id,
                                    m.key,
                                  );
                              final parcel = ParcelUpdate.parse(
                                a.progress!.login.$2,
                                m,
                                body,
                              );
                              final store = widget.trips ?? DeviceMemoryStore();
                              final old = (await store.read())
                                  .where((r) => r.id == parcel.id)
                                  .firstOrNull;
                              final next = parcel.merge(old);
                              if (!ctx.mounted ||
                                  ModalRoute.of(ctx)?.isCurrent != true) {
                                return;
                              }
                              final accept = await showDialog<bool>(
                                context: ctx,
                                builder: (dialog) => AlertDialog(
                                  title: Text(
                                    old == null ? '新建物流档案' : '更新物流档案',
                                  ),
                                  scrollable: true,
                                  content: Text(
                                    [
                                      m.sender,
                                      '运单号 ${parcel.number}',
                                      '邮件日期 ${isoDay(parcel.event.date)}',
                                      '物流状态 · ${parcel.event.kind.label}',
                                      if (next.searchable) '该档案允许检索和引用',
                                    ].join('\n'),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(dialog),
                                      child: const Text('取消'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dialog, true),
                                      child: const Text('确认登记'),
                                    ),
                                  ],
                                ),
                              );
                              if (accept != true ||
                                  !ctx.mounted ||
                                  ModalRoute.of(ctx)?.isCurrent != true) {
                                return;
                              }
                              await store.write(old, next);
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(content: Text('已保存到订单与物流')),
                                );
                              }
                            } on FormatException catch (e) {
                              error = e.message;
                            } catch (_) {
                              error = '物流登记失败，请检查邮件和本机存储';
                            } finally {
                              if (ctx.mounted) refresh(() => busy = false);
                            }
                          },
                  ),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    FilterChip(
                      label: const Text('重要'),
                      selected: priority,
                      onSelected: busy
                          ? null
                          : (v) => refresh(() => priority = v),
                    ),
                    FilterChip(
                      label: const Text('跟进'),
                      selected: follow,
                      onSelected: busy
                          ? null
                          : (v) => refresh(() {
                              follow = v;
                              if (v) replied = false;
                            }),
                    ),
                    FilterChip(
                      label: const Text('已回复'),
                      selected: replied,
                      onSelected: busy
                          ? null
                          : (v) => refresh(() {
                              replied = v;
                              if (v) follow = false;
                            }),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: 4000,
                  enabled: !busy,
                  onChanged: (_) => refresh(() {}),
                  decoration: const InputDecoration(labelText: '本机回复草稿'),
                ),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(LucideIcons.penLine),
                      label: const Text('起草回复'),
                      onPressed: busy || controller.text.isNotEmpty
                          ? null
                          : () => refresh(() => controller.text = m.suggestion),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '转到系统邮箱回复',
                      icon: const Icon(LucideIcons.reply),
                      onPressed:
                          busy ||
                              controller.text.trim().isEmpty ||
                              a.progress!.paused
                          ? null
                          : () => compose(ctx, refresh),
                    ),
                    IconButton(
                      tooltip: '复制草稿',
                      icon: const Icon(LucideIcons.copy),
                      onPressed: controller.text.isEmpty
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(text: controller.text),
                              );
                              if (ctx.mounted) refresh(() => error = '已复制');
                            },
                    ),
                  ],
                ),
                if (error != null) Text(error!),
                FilledButton.icon(
                  icon: const Icon(LucideIcons.check),
                  label: const Text('保存到本机'),
                  onPressed: busy
                      ? null
                      : () async {
                          refresh(() => busy = true);
                          final next = draft();
                          try {
                            await widget.save(a.id, m, next);
                            if (ctx.mounted) Navigator.pop(ctx, next);
                          } catch (_) {
                            if (ctx.mounted) {
                              refresh(() {
                                busy = false;
                                error = '保存失败，请重试或复制草稿后重新打开';
                              });
                            }
                          }
                        },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => a.progress!.inbox.messages[m.key] = updated);
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = mailboxes
        .where((a) => a.progress?.inbox.enabled == true && !a.progress!.paused)
        .toList();
    final selected = accounts.where((a) => a.id == account).firstOrNull;
    final unavailable = account != 0 && selected == null;
    final failures = accounts.where(
      (a) => (account == 0 || a.id == account) && a.progress!.failed,
    );
    final entries =
        [
          for (final a in accounts)
            if (account == 0 || a.id == account)
              for (final m in a.progress!.inbox.messages.values)
                if ((group == null || group == m.group) &&
                    (!pending || m.pending) &&
                    (!important || m.priority) &&
                    '${m.sender} ${m.text}'.toLowerCase().contains(query))
                  (a, m),
        ]..sort(
          (a, b) => (b.$2.sent?.millisecondsSinceEpoch ?? 0).compareTo(
            a.$2.sent?.millisecondsSinceEpoch ?? 0,
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('统一收件箱'),
        actions: [
          IconButton(
            tooltip: '刷新收件箱',
            onPressed: refreshing ? null : refreshInbox,
            icon: refreshing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(LucideIcons.refreshCw),
          ),
          PopupMenuButton<int>(
            tooltip: '筛选账户',
            initialValue: account,
            onSelected: (v) => setState(() => account = v),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 0, child: Text('全部账户')),
              for (final a in accounts)
                PopupMenuItem(
                  value: a.id,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.progress!.login.$2),
                      Text(
                        a.progress!.login.$1,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
            icon: const Icon(LucideIcons.users),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
              itemCount: entries.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        decoration: const InputDecoration(
                          hintText: '发件人、主题或摘要',
                          prefixIcon: Icon(LucideIcons.search),
                        ),
                        onChanged: (s) =>
                            setState(() => query = s.trim().toLowerCase()),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 6,
                          children: [
                            FilterChip(
                              label: const Text('待回复'),
                              selected: pending,
                              onSelected: (v) => setState(() => pending = v),
                            ),
                            FilterChip(
                              label: const Text('重要'),
                              selected: important,
                              onSelected: (v) => setState(() => important = v),
                            ),
                            for (final g in MailGroup.values)
                              FilterChip(
                                label: Text(g.label),
                                selected: group == g,
                                onSelected: (v) =>
                                    setState(() => group = v ? g : null),
                              ),
                          ],
                        ),
                      ),
                      if (selected != null)
                        Text(selected.progress!.accountLabel),
                      if (readFailed) const Text('读取失败，正在显示上次的邮件'),
                      for (final a in failures)
                        Text('${a.progress!.accountLabel} · 同步失败，显示本机邮件'),
                      if (unavailable)
                        TextButton.icon(
                          onPressed: () => setState(() => account = 0),
                          icon: const Icon(LucideIcons.users),
                          label: const Text('该邮箱不可用，查看全部账户'),
                        )
                      else if (entries.isEmpty)
                        const Center(child: Text('暂无匹配邮件')),
                    ],
                  );
                }
                final (a, m) = entries[index - 1];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => edit(a, m),
                  title: Text(
                    m.subject,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          if (m.sent != null) isoDay(m.sent!),
                          m.group.label,
                          if (m.priority) '重要',
                          if (m.pending) '待回复',
                          if (m.draft.isNotEmpty) '草稿',
                          if (m.replied) '已回复',
                        ].join(' · '),
                      ),
                      if (m.preview.isNotEmpty)
                        Text(
                          m.preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Text(
                        a.progress!.accountLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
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
