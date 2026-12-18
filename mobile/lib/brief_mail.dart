import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'inbox.dart';
import 'mail_sync.dart';

typedef MailNotice = ({int account, String address, InboxMessage message});
typedef SaveMail = Future<void> Function(int, InboxMessage, InboxMessage);

List<MailNotice> mailNotices(Iterable<MailAccount> accounts) {
  final result = <MailNotice>[];
  for (final a in accounts) {
    final p = a.progress;
    if (p == null || p.paused || !p.inbox.enabled) continue;
    for (final m in p.inbox.messages.values) {
      if (m.replied || (!m.priority && !m.pending)) continue;
      result.add((account: a.id, address: p.login.$2, message: m));
    }
  }
  result.sort((a, b) {
    if (a.message.priority != b.message.priority) {
      return a.message.priority ? -1 : 1;
    }
    return (b.message.sent?.millisecondsSinceEpoch ?? 0).compareTo(
      a.message.sent?.millisecondsSinceEpoch ?? 0,
    );
  });
  return result;
}

class BriefMail extends StatefulWidget {
  const BriefMail({super.key, required this.items, required this.onAction});
  final List<MailNotice> items;
  final Future<void> Function(MailNotice, String) onAction;
  @override
  State<BriefMail> createState() => _BriefMailState();
}

class _BriefMailState extends State<BriefMail> {
  int count = 5;
  bool showLater = false;
  bool saving = false;
  Future<void> act(MailNotice item, String action) async {
    if (saving || !widget.items.contains(item)) return;
    setState(() => saving = true);
    try {
      await widget.onAction(item, action);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final pending = widget.items
        .where((item) => !item.message.hiddenInBrief(now))
        .toList();
    final later = widget.items
        .where((item) => item.message.hiddenInBrief(now))
        .toList();
    final rows = [...pending, if (showLater) ...later];
    return ExpansionTile(
      leading: const Icon(LucideIcons.mailOpen),
      tilePadding: EdgeInsets.zero,
      title: Text('重要与待回复 · ${pending.length}'),
      subtitle: later.isEmpty ? null : Text('已延后 ${later.length} 封'),
      children: [
        if (later.isNotEmpty)
          TextButton.icon(
            icon: Icon(showLater ? LucideIcons.eyeOff : LucideIcons.eye),
            label: Text(showLater ? '隐藏已延后邮件' : '查看已延后邮件'),
            onPressed: () => setState(() {
              showLater = !showLater;
              if (showLater) count = rows.length + later.length;
            }),
          ),
        for (final row in rows.take(count)) _tile(row, now),
        if (rows.length > count)
          TextButton.icon(
            icon: const Icon(LucideIcons.chevronDown),
            label: const Text('显示更多邮件'),
            onPressed: () => setState(() => count += 10),
          ),
      ],
    );
  }

  Widget _tile(MailNotice item, DateTime now) {
    final m = item.message;
    final hidden = m.hiddenInBrief(now);
    return ExpansionTile(
      key: ValueKey((item.account, m.key)),
      tilePadding: EdgeInsets.zero,
      title: Text(m.subject, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (m.priority) '重要',
          if (m.pending) '待回复',
          if (hidden) '已延后',
          if (m.sent != null) isoDay(m.sent!),
          m.sender,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '收件 · ${item.address}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        Text(m.preview.isEmpty ? '暂无正文摘要' : m.preview),
        Wrap(
          children: [
            if (hidden)
              IconButton(
                tooltip: '恢复显示',
                onPressed: saving ? null : () => act(item, 'restore'),
                icon: const Icon(LucideIcons.undo2),
              )
            else ...[
              IconButton(
                tooltip: '一小时后再显示',
                onPressed: saving ? null : () => act(item, 'hour'),
                icon: const Icon(LucideIcons.alarmClock),
              ),
              IconButton(
                tooltip: '今天忽略',
                onPressed: saving ? null : () => act(item, 'tomorrow'),
                icon: const Icon(LucideIcons.eyeOff),
              ),
            ],
            IconButton(
              tooltip: '标记已回复',
              onPressed: saving ? null : () => act(item, 'replied'),
              icon: const Icon(LucideIcons.mailCheck),
            ),
            IconButton(
              tooltip: '交给电脑助理起草回复',
              onPressed: saving ? null : () => act(item, 'ask'),
              icon: const Icon(LucideIcons.monitor),
            ),
          ],
        ),
      ],
    );
  }
}
