import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'personal_storage.dart';
import 'vault.dart';

class VersionsPage extends StatefulWidget {
  const VersionsPage({
    super.key,
    required this.store,
    required this.slot,
    this.vault,
  });
  final PersonalStorage store;
  final String slot;
  final Vault? vault;
  @override
  State<VersionsPage> createState() => _VersionsPageState();
}

class _VersionsPageState extends State<VersionsPage> {
  late final versions = widget.store.versions(widget.slot);
  late Future<DateTime?> rotated = widget.store.lastRotation();
  late Future<bool> cleanup = widget.store.retryKeyCleanup();
  bool busy = false;
  String? error;
  String label(String action) => switch (action) {
    'lock' => '开启账本锁',
    'migration' => '迁移完成',
    'backup' => '迁移前备份',
    'save' => '自动保存',
    'sync' => '设备同步',
    'family' => '家庭共享入账',
    _ => '恢复自版本 ${action.split(':').last}',
  };
  Future<void> history() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final events = await widget.store.restoreHistory(widget.slot);
      if (!mounted) return;
      setState(() => busy = false);
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('恢复记录'),
              trailing: IconButton(
                tooltip: '关闭恢复记录',
                icon: const Icon(LucideIcons.x),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            if (events.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Text('暂无恢复记录'))
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: events.length,
                  itemBuilder: (context, index) {
                    final event = events[index];
                    return ListTile(
                      title: Text(event.stamp.toString().substring(0, 19)),
                      subtitle: Text(
                        '恢复前版本 ${event.previous} · 来源版本 ${event.source}\n恢复后版本 ${event.result}',
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '恢复记录校验失败，请重新打开';
        });
      }
    }
  }

  Future<void> rotate() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('更换本机存储密钥？'),
        scrollable: true,
        content: const Text('日程、账本、历史版本和授权记录将重新加密。账本密码、设备指纹和已导出文件保持不变。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            icon: const Icon(LucideIcons.keyRound),
            onPressed: () => Navigator.pop(ctx, true),
            label: const Text('确认更换'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final removed = await widget.store.rotateKey();
      if (!mounted) return;
      rotated = widget.store.lastRotation();
      cleanup = Future.value(removed);
    } catch (_) {
      error = '密钥更换失败，请检查可用空间和存储权限';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> preview(SavedVersion item) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final p = await widget.store.preview(
        widget.slot,
        item.id,
        vault: widget.vault,
      );
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('恢复版本 ${item.id}？'),
          scrollable: true,
          content: Text(
            [
              (item.stamp.toString().substring(0, 19)),
              if (widget.slot == ledgerKey) ...[
                '流水数 · ${p.current.records} → ${p.target.records}',
                '账户与账单 · ${p.current.positions} → ${p.target.positions}',
                '净资产 · ¥${yuan(p.current.balance)} → ¥${yuan(p.target.balance)}',
                '当前账本将被替换。',
              ] else ...[
                '事项数 · ${p.current.records} → ${p.target.records}',
                '当前日程和自动化规则将被替换。',
              ],
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.history),
              label: const Text('确认恢复'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true) return;
      await widget.store.restore(p);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is FormatException ? e.message : '版本校验失败，请重新打开',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.slot == ledgerKey ? '账本历史版本' : '日程历史版本'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: FutureBuilder<List<SavedVersion>>(
              future: versions,
              builder: (context, state) {
                if (state.hasError) return const Center(child: Text('版本读取失败'));
                if (!state.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final rows = state.data!;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                  children: [
                    if (busy) const LinearProgressIndicator(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('恢复记录'),
                      leading: const Icon(LucideIcons.history),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: busy ? null : history,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('更换本机存储密钥'),
                      leading: const Icon(LucideIcons.keyRound),
                      subtitle: FutureBuilder<DateTime?>(
                        future: rotated,
                        builder: (_, state) => Text(
                          state.hasError
                              ? '读取失败'
                              : state.data == null
                              ? '本机加密'
                              : '上次更换 · ${state.data.toString().substring(0, 19)}',
                        ),
                      ),
                      onTap: busy ? null : rotate,
                    ),
                    FutureBuilder<bool>(
                      future: cleanup,
                      builder: (_, state) {
                        if (state.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        if (state.data == true) return const SizedBox.shrink();
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('旧密钥清理未确认'),
                          trailing: IconButton(
                            tooltip: '重试清理',
                            icon: const Icon(LucideIcons.refreshCw),
                            onPressed: busy
                                ? null
                                : () => setState(() {
                                    cleanup = widget.store.retryKeyCleanup();
                                  }),
                          ),
                        );
                      },
                    ),
                    const Divider(),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (rows.isEmpty) const Center(child: Text('暂无历史版本')),
                    for (final (i, row) in rows.indexed)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${row.stamp.toString().substring(0, 19)}${i == 0 ? " · 当前" : ""}',
                        ),
                        subtitle: Text('版本 ${row.id} · ${label(row.action)}'),
                        trailing: i == 0
                            ? null
                            : const Icon(LucideIcons.history),
                        onTap: busy || i == 0 ? null : () => preview(row),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
