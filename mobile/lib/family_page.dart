import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'family_share.dart';
import 'ledger_data.dart';
import 'ledger_delta.dart';
import 'personal_storage.dart';
import 'vault.dart';

class FamilyPage extends StatefulWidget {
  const FamilyPage({
    super.key,
    required this.store,
    required this.month,
    required this.book,
    required this.onApplied,
    this.vault,
  });
  final PersonalStorage store;
  final String month;
  final Book book;
  final ValueChanged<Book> onApplied;
  final Vault? vault;
  @override
  State<FamilyPage> createState() => _FamilyPageState();
}

class _FamilyPageState extends State<FamilyPage> {
  DeviceKey? identity;
  List<FamilyGrant> grants = [];
  late Book book = widget.book;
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
      if (mounted) await task();
    } catch (e) {
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '操作失败，请核对文件、设备与存储权限';
    } finally {
      try {
        grants = await widget.store.grants(widget.month);
      } catch (_) {
        error = '授权列表读取失败';
        grants = [];
      }
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, String message, String action) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(message),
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

  Future<Uint8List?> pick() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    if ((await files.single.length() ?? 0) > familyFileLimit) {
      throw const FormatException('文件超过 4 MB');
    }
    return files.single.readAsBytes();
  }

  Future<void> write(Uint8List bytes, String name) async {
    final saved = await FilePicker.saveFile(
      fileName: '$name.family',
      bytes: bytes,
    );
    if (mounted && saved != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已导出加密文件')));
    }
  }

  Future<void> issue(String member, FamilyGrant? prior) async {
    var remote = prior?.remote ?? '';
    var role = prior?.role ?? FamilyRole.reader;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('授权给 $member'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: remote,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '成员设备公钥'),
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (s) => remote = s.trim(),
            ),
            DropdownButtonFormField(
              initialValue: role,
              items: [
                for (final r in FamilyRole.values)
                  DropdownMenuItem(value: r, child: Text(r.label)),
              ],
              onChanged: (r) => role = r!,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('核对'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final grant = FamilyGrant.issue(book, widget.month, member, remote, role);
    final bytes = await grant.invite(identity!, book);
    if (!await confirm(
      '核对设备指纹',
      '${identity!.fingerprint(remote)}\n$member · ${role.label}\n共享 ${widget.month} 成员名单、预算、分摊日期、净额与付款人。\n${prior == null ? "" : "本次授权会立即替换旧授权。"}',
      '授权并导出',
    )) {
      return;
    }
    await widget.store.changeGrant(prior, next: grant);
    if (mounted) await write(bytes, 'invite-${grant.id}');
  }

  Future<void> receive() async {
    final bytes = await pick();
    if (bytes == null) return;
    final view = await FamilyView.open(identity!, bytes);
    if (!await confirm(
          '核对账本主人指纹',
          identity!.fingerprint(view.owner),
          '一致，查看',
        ) ||
        !mounted) {
      return;
    }
    final reply = await Navigator.push<Uint8List>(
      context,
      MaterialPageRoute(
        builder: (_) => SharedMonth(view: view, device: identity!),
      ),
    );
    if (reply != null && mounted) await write(reply, 'reply-${view.grant.id}');
  }

  Future<void> review(FamilyGrant grant) async {
    final bytes = await pick();
    if (bytes == null) return;
    final change = await grant.review(identity!, book, bytes);
    final next = change.apply(book);
    if (!await confirm(
      '核对 ${grant.member} 的修改',
      [
        '${widget.month} · ${identity!.fingerprint(grant.remote)}',
        if (change.amount != null)
          '${change.day} 新增家庭支出 ¥${yuan(change.amount!)}（不扣个人账户）',
        if (change.budget != null)
          '预算 ¥${yuan(book.households[widget.month]!.budget)} → ¥${yuan(change.budget!)}',
        '入账后此授权失效。',
      ].join('\n'),
      '确认入账',
    )) {
      return;
    }
    final raw = await widget.vault?.seal(next) ?? jsonEncode(next);
    await widget.store.changeGrant(grant, ledger: raw);
    book = next;
    widget.onApplied(next);
  }

  @override
  Widget build(BuildContext context) {
    final device = identity;
    final family = book.households[widget.month];
    final current = {for (final g in grants) g.member: g};
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('家庭共享'),
          actions: [
            IconButton(
              icon: const Icon(LucideIcons.refreshCw),
              tooltip: '刷新授权',
              onPressed: busy ? null : () => run(() async {}),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.all(16),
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
                        tooltip: '复制公钥',
                        icon: const Icon(LucideIcons.copy),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: device.public),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(LucideIcons.fileInput),
                      onPressed: busy ? null : () => run(receive),
                      label: const Text('打开收到的邀请'),
                    ),
                    const Divider(height: 32),
                    Text(
                      '${widget.month} · 我的授权',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (family == null) const Text('本月尚未设置家庭预算'),
                    for (final member in {
                      ...?family?.members,
                      ...current.keys,
                    }) ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(member),
                        subtitle: Text(
                          current[member] == null
                              ? '未共享'
                              : '${current[member]!.role.label} · ${device.fingerprint(current[member]!.remote)}',
                        ),
                        trailing: family?.members.contains(member) == true
                            ? IconButton(
                                icon: const Icon(LucideIcons.userRoundPlus),
                                tooltip: '授权并导出',
                                onPressed: busy
                                    ? null
                                    : () => run(
                                        () => issue(member, current[member]),
                                      ),
                              )
                            : null,
                      ),
                      if (current[member] case final FamilyGrant grant)
                        Wrap(
                          children: [
                            if (grant.role != FamilyRole.reader)
                              TextButton.icon(
                                icon: const Icon(LucideIcons.fileInput),
                                onPressed: busy
                                    ? null
                                    : () => run(() => review(grant)),
                                label: const Text('核对回传'),
                              ),
                            TextButton.icon(
                              icon: const Icon(LucideIcons.unlink),
                              label: const Text('撤权'),
                              onPressed: busy
                                  ? null
                                  : () => run(() async {
                                      if (await confirm(
                                        '撤销 $member 的权限？',
                                        '旧回传文件将失效，已交付的副本仍可读取。',
                                        '确认撤权',
                                      )) {
                                        await widget.store.changeGrant(grant);
                                      }
                                    }),
                            ),
                          ],
                        ),
                      const Divider(),
                    ],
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

class SharedMonth extends StatefulWidget {
  const SharedMonth({super.key, required this.view, required this.device});
  final FamilyView view;
  final DeviceKey device;
  @override
  State<SharedMonth> createState() => _SharedMonthState();
}

class _SharedMonthState extends State<SharedMonth> {
  String amount = '', budget = '';
  late final month = widget.view.grant.month;
  late DateTime date = Book.key(DateTime.now()) == month
      ? DateTime.now()
      : DateTime.parse('$month-01');
  String? error;
  bool busy = false;
  Future<void> submit() async {
    setState(() => busy = true);
    try {
      final bytes = await widget.view.reply(
        widget.device,
        day: amount.isEmpty ? null : isoDay(date),
        amount: amount.isEmpty ? null : parseCents(amount),
        budget: budget.isEmpty ? null : parseCents(budget),
      );
      if (mounted) Navigator.pop(context, bytes);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is FormatException ? e.message : '回传文件生成失败';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final total = view.expenses.fold<int>(0, (n, e) => n + e.amount);
    return Scaffold(
      appBar: AppBar(title: Text('$month · ${view.grant.role.label}')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: view.expenses.length + 1,
              itemBuilder: (_, i) {
                if (i > 0) {
                  final row = view.expenses[i - 1];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.payer),
                    subtitle: Text(row.day),
                    trailing: Text('¥${yuan(row.amount)}'),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '已用 ¥${yuan(total)} / ¥${yuan(view.budget)}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: (total / view.budget).clamp(0, 1),
                    ),
                    Text(view.members.join('、')),
                    if (view.grant.role != FamilyRole.reader) ...[
                      const Divider(height: 28),
                      Text('付款人 · ${view.grant.member}'),
                      TextButton.icon(
                        icon: const Icon(LucideIcons.calendar),
                        label: Text(isoDay(date)),
                        onPressed: () async {
                          final chosen = await showDatePicker(
                            context: context,
                            initialDate: date,
                            firstDate: DateTime.parse('$month-01'),
                            lastDate: DateTime(date.year, date.month + 1, 0),
                          );
                          if (chosen != null && mounted) {
                            setState(() => date = chosen);
                          }
                        },
                      ),
                      TextField(
                        decoration: const InputDecoration(labelText: '新增支出（元）'),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (v) => amount = v.trim(),
                      ),
                      if (view.grant.role == FamilyRole.manager)
                        TextField(
                          decoration: const InputDecoration(
                            labelText: '新预算（选填，元）',
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (v) => budget = v.trim(),
                        ),
                      if (error != null)
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      FilledButton.icon(
                        icon: const Icon(LucideIcons.download),
                        onPressed: busy ? null : submit,
                        label: const Text('生成回传文件'),
                      ),
                    ],
                    const Divider(height: 28),
                    Text('已分摊 ${view.expenses.length} 笔'),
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
