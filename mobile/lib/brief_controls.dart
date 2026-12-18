import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'agenda.dart';
import 'knowledge.dart';
import 'memory_store.dart';

enum BriefChoice { hour, tomorrow, restore, ask }

class BriefItem {
  BriefItem(this.category, Object version, this.draft, this.current)
    : key = sha256
          .convert(utf8.encode(jsonEncode([category, version])))
          .toString();

  final String category, key, draft;
  final Future<bool> Function() current;
}

class BriefVisibility {
  BriefVisibility(this.store);
  final MemoryStore store;
  Map<String, int> _until = {};

  bool quiet(BriefItem item, DateTime now) =>
      (_until[item.key] ?? 0) > now.millisecondsSinceEpoch;

  Map<String, int> _decode(Memory? row, DateTime now) {
    if (row == null) return {};
    final result = Map<String, int>.from(jsonDecode(row.body));
    result.removeWhere((_, end) => end <= now.millisecondsSinceEpoch);
    return result;
  }

  Future<void> load(DateTime now) async {
    _until = _decode((await store.read()).singleOrNull, now);
  }

  Future<void> set(BriefItem item, BriefChoice action, DateTime now) async {
    final old = (await store.read()).singleOrNull;
    final next = _decode(old, now);
    switch (action) {
      case BriefChoice.hour:
        next[item.key] = now
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch;
      case BriefChoice.tomorrow:
        next[item.key] = day(now, 1).millisecondsSinceEpoch;
      case BriefChoice.restore:
        next.remove(item.key);
      case BriefChoice.ask:
        throw ArgumentError.value(action);
    }
    final body = jsonEncode(next);
    if (next.isNotEmpty) {
      await store.write(
        old,
        old?.change(body: body) ??
            Memory(
              id: 'visibility',
              subject: Subject.preference,
              title: '简报显示',
              body: body,
              date: day(now),
              allowed: false,
            ),
      );
    } else if (old != null) {
      await store.write(old, null);
    }
    _until = next;
  }
}

typedef BriefTile = Widget Function(
  BriefItem item,
  Widget Function(Widget menu) build,
);

class BriefControl extends StatelessWidget {
  const BriefControl({
    super.key,
    required this.item,
    required this.quiet,
    required this.onSelect,
    required this.content,
  });
  final BriefItem item;
  final bool quiet;
  final ValueChanged<BriefChoice>? onSelect;
  final Widget Function(Widget menu) content;

  @override
  Widget build(BuildContext context) {
    if (quiet) {
      return ListTile(
        dense: true,
        leading: const Icon(LucideIcons.clock),
        title: Text('${item.category}已暂藏'),
        trailing: TextButton(
          onPressed: onSelect == null
              ? null
              : () => onSelect!(BriefChoice.restore),
          child: const Text('恢复显示'),
        ),
      );
    }
    return content(
      PopupMenuButton<BriefChoice>(
        tooltip: '${item.category}操作',
        enabled: onSelect != null,
        icon: const Icon(LucideIcons.ellipsisVertical),
        onSelected: onSelect,
        itemBuilder: (_) => const [
          PopupMenuItem(value: BriefChoice.hour, child: Text('一小时后再显示')),
          PopupMenuItem(value: BriefChoice.tomorrow, child: Text('今天忽略')),
          PopupMenuItem(value: BriefChoice.ask, child: Text('交给电脑助理起草')),
        ],
      ),
    );
  }
}
