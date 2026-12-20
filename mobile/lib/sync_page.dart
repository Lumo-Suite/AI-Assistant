import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'ledger_data.dart';
import 'ledger_delta.dart';
import 'ledger_comparison.dart';
import 'lan_buttons_stub.dart' if (dart.library.io) 'lan_buttons.dart';
import 'personal_storage.dart';
import 'mail_sync.dart' show scheduleLedger, supportsMailSync;
import 'vault.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({
    super.key,
    required this.store,
    required this.book,
    this.vault,
  });
  final PersonalStorage store;
  final Book book;
  final Vault? vault;
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  late Book book = widget.book;
  DeviceKey? identity;
  List<Channel> peers = [];
  LedgerSchedule? schedule;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    run(() async {});
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      identity ??= await widget.store.identity();
      if (!mounted) return;
      await task();
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
              ? e.message
              : '操作失败，请核对设备、文件和存储权限',
        );
      }
    } finally {
      try {
        final current = await widget.store.peers();
        if (supportsMailSync) schedule = await widget.store.ledgerSchedule();
        if (mounted) setState(() => peers = current);
      } catch (_) {
        if (mounted) setState(() => error = '设备列表读取失败');
      }
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String message, String action) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
            scrollable: true,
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
  }

  Future<void> pair() async {
    var input = '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加个人设备'),
        content: TextField(
          maxLines: 3,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (v) => input = v.trim(),
          decoration: const InputDecoration(labelText: '对方设备公钥'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input),
            child: const Text('核对'),
          ),
        ],
      ),
    );
    if (value == null) return;
    await identity!.derive(value);
    if (await confirm(
          '两端指纹是否一致？',
          '${identity!.fingerprint(value)}\n\n对方将获得个人账本同步权限。仅配对自己的设备。',
          '指纹一致，授权',
        ) &&
        mounted) {
      await widget.store.exchange(Channel(value));
    }
  }

  Future<void> export(Channel peer) async {
    final device = identity!;
    if (!await confirm(
      '导出加密账本更新？',
      '设备指纹 · ${device.fingerprint(peer.remote)}\n包含个人财务资料，仅交给这台设备。',
      '导出',
    )) {
      return;
    }
    if (!mounted) return;
    final packet = await prepare(peer);
    if (!mounted) return;
    await FilePicker.saveFile(
      fileName:
          'ledger-${device.fingerprint(peer.remote)}-${packet.cursor}.delta',
      bytes: utf8.encode(packet.sent!),
    );
  }

  Future<Channel> prepare(Channel peer) async {
    if (peer.sent != null) {
      await widget.store.verifyPeer(peer);
      return peer;
    }
    final next = await peer.send(identity!, book);
    await widget.store.exchange(next);
    return next;
  }

  Future<void> receive(Channel peer) async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty || !mounted) return;
    if ((await files.single.length() ?? 0) > 16 * 1024 * 1024) {
      throw const FormatException('更新超过 16 MB');
    }
    await accept(await preview(peer, await files.single.readAsBytes()));
  }

  Future<DeltaReview> preview(Channel peer, Uint8List bytes) async {
    final result = await peer.receive(identity!, book, bytes);
    await widget.store.verifyPeer(peer);
    return result;
  }

  Future<void> automatic(Channel peer, bool enable) async {
    if (!enable) {
      await widget.store.setLedgerSchedule(peer.remote, null);
      await scheduleLedger(false);
      return;
    }
    var input = '';
    final endpoint = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('授权后台同步？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('设备指纹 · ${identity!.fingerprint(peer.remote)}'),
            const Text('系统约每 30 分钟尝试连接。允许与该设备双向交换账本，自动合并无冲突的独立流水。删除与冲突需手动核对。'),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 21,
              decoration: const InputDecoration(
                labelText: '对端固定地址与端口',
                hintText: '192.168.1.5:45678',
              ),
              onChanged: (v) => input = v,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input),
            child: const Text('授权并开启'),
          ),
        ],
      ),
    );
    if (endpoint == null || !mounted) return;
    final target = checkedTarget(endpoint);
    await widget.store.setLedgerSchedule(peer.remote, target);
    try {
      await scheduleLedger(true);
    } catch (_) {
      final current = await widget.store.ledgerSchedule();
      if (current?.remote == peer.remote && current?.endpoint == target) {
        await widget.store.setLedgerSchedule(
          peer.remote,
          null,
          expected: current!.id,
        );
      }
      throw const FormatException('系统任务注册失败，请重试');
    }
  }

  Future<void> duplex(Channel peer) async {
    var current = peer;
    final review = await duplexDialog(
      context,
      identity!,
      peer,
      book,
      allowHidden:
          widget.vault == null && defaultTargetPlatform == TargetPlatform.macOS,
      verify: (current) => widget.store.verifyPeer(current, checkLedger: true),
      persist: (next, updated) async {
        final raw = updated == null
            ? null
            : await widget.vault?.seal(updated) ?? jsonEncode(updated);
        await widget.store.exchange(next, ledger: raw);
        current = next;
        if (updated != null) book = updated;
      },
    );
    if (!mounted) return;
    try {
      if (review != null) {
        await widget.store.verifyPeer(current, checkLedger: true);
        if (!mounted) return;
        final result = await reviewBook(review);
        if (result != null) book = result;
      }
    } finally {
      if (mounted && !identical(book, widget.book)) {
        Navigator.pop(context, book);
      }
    }
  }

  Future<void> accept(DeltaReview review) async {
    if (!mounted) return;
    final result = await reviewBook(review);
    if (result != null && mounted) Navigator.pop(context, result);
  }

  Future<Book?> reviewBook(DeltaReview review) async {
    final result = await Navigator.push<Book>(
      context,
      MaterialPageRoute(builder: (_) => DeltaPage(review: review)),
    );
    if (result == null || !mounted) return null;
    final raw = await widget.vault?.seal(result) ?? jsonEncode(result);
    await widget.store.exchange(review.next, ledger: raw);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final device = identity;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('个人设备同步'),
          actions: [
            IconButton(
              icon: const Icon(LucideIcons.refreshCw),
              tooltip: '刷新',
              onPressed: busy ? null : () => run(() async {}),
            ),
            IconButton(
              icon: const Icon(LucideIcons.plus),
              tooltip: '添加设备',
              onPressed: busy || device == null ? null : () => run(pair),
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
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (device != null) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('本机公钥'),
                      subtitle: SelectableText(device.public),
                      trailing: IconButton(
                        tooltip: '复制本机公钥',
                        icon: const Icon(LucideIcons.copy),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: device.public),
                        ),
                      ),
                    ),
                    const Divider(),
                    if (!busy && peers.isEmpty)
                      const Center(child: Text('暂无授权设备')),
                    for (final peer in peers)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            device.fingerprint(peer.remote),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '同步序号 ${peer.cursor} · ${peer.canSend(device) ? "等待导出" : "等待接收"}',
                          ),
                          if (supportsMailSync &&
                              (schedule?.remote == peer.remote ||
                                  schedule == null && widget.vault == null))
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('后台同步'),
                              subtitle: schedule == null
                                  ? null
                                  : Text(
                                      '${schedule!.endpoint}\n${schedule!.status} · ${schedule!.stamp.toLocal().toString().substring(0, 16)}',
                                    ),
                              value: schedule != null,
                              onChanged: busy
                                  ? null
                                  : (v) => run(() => automatic(peer, v)),
                            ),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (!kIsWeb)
                                TextButton.icon(
                                  icon: const Icon(LucideIcons.refreshCw),
                                  label: const Text('双向同步'),
                                  onPressed: busy
                                      ? null
                                      : () => run(() => duplex(peer)),
                                ),
                              ...lanButtons(
                                context,
                                device,
                                peer,
                                busy: busy,
                                run: run,
                                prepare: () => prepare(peer),
                                preview: (bytes) => preview(peer, bytes),
                                accept: accept,
                              ),
                              if (peer.canSend(device) || peer.sent != null)
                                TextButton.icon(
                                  icon: const Icon(LucideIcons.download),
                                  label: Text(
                                    peer.sent == null ? '导出更新' : '重发上次更新',
                                  ),
                                  onPressed: busy
                                      ? null
                                      : () => run(() => export(peer)),
                                ),
                              if (!peer.canSend(device))
                                TextButton.icon(
                                  icon: const Icon(LucideIcons.fileInput),
                                  label: const Text('接收更新'),
                                  onPressed: busy
                                      ? null
                                      : () => run(() => receive(peer)),
                                ),
                              IconButton(
                                icon: const Icon(LucideIcons.unlink),
                                tooltip: '撤销设备',
                                onPressed: busy
                                    ? null
                                    : () => run(() async {
                                        if (await confirm(
                                          '撤销此设备？',
                                          '${device.fingerprint(peer.remote)}\n此公钥将永久停用，已交付的文件和数据仍保留在接收端。',
                                          '确认撤销',
                                        )) {
                                          await widget.store.exchange(
                                            peer,
                                            revoke: true,
                                          );
                                          if (schedule?.remote == peer.remote) {
                                            await scheduleLedger(false);
                                          }
                                        }
                                      }),
                              ),
                            ],
                          ),
                          const Divider(),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DeltaPage extends StatefulWidget {
  const DeltaPage({super.key, required this.review});
  final DeltaReview review;
  @override
  State<DeltaPage> createState() => _DeltaPageState();
}

class _DeltaPageState extends State<DeltaPage> {
  late final choices = <String, bool>{
    for (final row in widget.review.rows)
      if (!row.needsDecision && !widget.review.moved.contains(row.name))
        row.name: true,
  };
  String? error;
  void apply() {
    try {
      Navigator.pop(context, widget.review.merge(choices));
    } catch (_) {
      setState(() => error = '账本关联不完整或有重复凭据，请核对选择');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.review.rows;
    return Scaffold(
      appBar: AppBar(title: const Text('核对账本更新')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton.icon(
                icon: const Icon(LucideIcons.check),
                onPressed: choices.length == rows.length ? apply : null,
                label: Text('确认同步 · ${choices.length}/${rows.length}'),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: rows.isEmpty
                ? const Center(child: Text('无内容差异，待确认进度'))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 28),
                    itemBuilder: (_, i) {
                      final row = rows[i];
                      final moved = widget.review.moved.contains(row.name);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${row.label} · ${moved
                                ? row.remote == null
                                      ? "转入关联账户"
                                      : "转为独立流水"
                                : row.conflict
                                ? "冲突"
                                : row.remote == null
                                ? "删除"
                                : row.local == null
                                ? "新增"
                                : "变更"}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (row.evidenceChanges.isNotEmpty)
                            Text(
                              row.evidenceChanges.join(' · '),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          Text('本机 · ${row.describe(row.local)}'),
                          Text('对方 · ${row.describe(row.remote)}'),
                          if (row.name == 'accounts') ...[
                            LedgerComparison(row: row),
                            if (widget.review.moved.isNotEmpty)
                              Text(
                                '含 ${widget.review.moved.length} 笔流水关联变更，整组采用同一版本',
                              ),
                          ],
                          if (moved && row.conflict)
                            Text(
                              '流水金额或内容冲突',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          if (moved)
                            const Text('随账户及关联资料一起确认')
                          else ...[
                            const SizedBox(height: 8),
                            SegmentedButton<bool>(
                              emptySelectionAllowed: true,
                              showSelectedIcon: false,
                              segments: [
                                const ButtonSegment(
                                  value: false,
                                  label: Text('保留本机'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text(
                                    row.remote == null ? '接受删除' : '采用对方',
                                  ),
                                ),
                              ],
                              selected: {?choices[row.name]},
                              onSelectionChanged: (v) => setState(() {
                                error = null;
                                for (final key in [
                                  row.name,
                                  if (row.name == 'accounts')
                                    ...widget.review.moved,
                                ]) {
                                  if (v.isEmpty) {
                                    choices.remove(key);
                                  } else {
                                    choices[key] = v.single;
                                  }
                                }
                              }),
                            ),
                            if (row.name.startsWith('item:') &&
                                row.needsDecision &&
                                choices.containsKey(row.name))
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  row.billOutcome(choices[row.name]!),
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                ),
                              ),
                          ],
                        ],
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}
