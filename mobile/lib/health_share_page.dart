import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'family_share.dart';
import 'ledger_delta.dart';
import 'personal_storage.dart';

class HealthSharePage extends StatefulWidget {
  const HealthSharePage({
    super.key,
    this.member,
    this.lines = const [],
    this.device,
  });
  final String? member;
  final List<String> lines;
  final DeviceKey? device;
  @override
  State<HealthSharePage> createState() => _HealthSharePageState();
}

class _HealthSharePageState extends State<HealthSharePage> {
  DeviceKey? device;
  final selected = <int>{};
  String other = '';
  String? error;
  HealthSummary? received;
  bool busy = false, verified = false;
  bool get sending => widget.member != null;
  late final AppLifecycleListener lifecycle;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () {
        generation++;
        if (sending && !busy && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context);
        } else {
          setState(() {
            verified = false;
            selected.clear();
            received = null;
          });
        }
      },
    );
    initDevice();
  }

  Future<void> initDevice() async {
    try {
      final key = widget.device ?? await PersonalStorage().identity();
      if (mounted) setState(() => device = key);
    } catch (_) {
      if (mounted) setState(() => error = '设备密钥暂不可用');
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> process() async {
    final key = device;
    if (busy || key == null || !verified) return;
    final request = generation;
    final remote = other;
    setState(() {
      busy = true;
      error = null;
      received = null;
    });
    try {
      if (sending) {
        final summary = HealthSummary(widget.member!, [
          for (final i in selected) widget.lines[i],
        ]);
        final packet = await summary.seal(key, remote);
        if (!mounted || generation != request) return;
        final saved = await FilePicker.saveFile(
          fileName: 'summary.health',
          bytes: packet,
        );
        if (mounted && saved != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已导出加密摘要')));
          Navigator.pop(context);
        }
      } else {
        final files = await FilePicker.pickFiles(type: FileType.any);
        if (files.isEmpty || !mounted) return;
        final size = await files.single.length();
        if (size == null || size < 1 || size > familyFileLimit) {
          throw const FormatException('请选择不超过 4 MB 的加密摘要');
        }
        final data = await HealthSummary.open(
          key,
          remote,
          await files.single.readAsBytes(),
        );
        if (!mounted) return;
        if (generation != request) {
          // A system picker may background the app. Require renewed consent.
          if (!await confirmReturn(key.fingerprint(remote))) return;
        }
        if (mounted) setState(() => received = data);
      }
    } catch (e) {
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '操作未完成，请核对文件和设备公钥';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          verified = false;
        });
      }
    }
  }

  Future<bool> confirmReturn(String fingerprint) async {
    final current = generation;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('核对发送设备'),
        content: Text(fingerprint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认查看'),
          ),
        ],
      ),
    );
    return ok == true && current == generation;
  }

  @override
  Widget build(BuildContext context) {
    final local = device;
    return Scaffold(
      appBar: AppBar(title: Text(sending ? '分享健康摘要' : '查看加密摘要')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              children: [
                if (local != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('本机公钥'),
                    subtitle: SelectableText(local.public),
                    trailing: IconButton(
                      tooltip: '复制本机公钥',
                      icon: const Icon(LucideIcons.copy),
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: local.public)),
                    ),
                  ),
                  TextField(
                    enabled: !busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLength: 44,
                    decoration: InputDecoration(
                      labelText: sending ? '接收设备公钥' : '发送设备公钥',
                    ),
                    onChanged: (v) => setState(() {
                      other = v.trim();
                      verified = false;
                      received = null;
                      error = null;
                    }),
                  ),
                  if (sending) ...[
                    Text(
                      '${widget.member} · 已选 ${selected.length} 条',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final (i, line) in widget.lines.indexed)
                      CheckboxListTile(
                        title: Text(line),
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(i),
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  selected.add(i);
                                } else {
                                  selected.remove(i);
                                }
                                verified = false;
                              }),
                      ),
                    const Text('仅在成员同意后导出。已交付的副本无法撤回。'),
                  ],
                  if (other.length == 44)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: verified,
                      title: const Text('双方已核对指纹'),
                      subtitle: Text(local.fingerprint(other)),
                      onChanged: busy
                          ? null
                          : (v) => setState(() => verified = v == true),
                    ),
                  FilledButton.icon(
                    icon: Icon(
                      sending ? LucideIcons.download : LucideIcons.fileInput,
                    ),
                    label: Text(sending ? '导出已选摘要' : '打开加密摘要'),
                    onPressed: busy || !verified || sending && selected.isEmpty
                        ? null
                        : process,
                  ),
                  if (received case final summary?) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${summary.member} · 只读'),
                      trailing: IconButton(
                        tooltip: '关闭摘要',
                        icon: const Icon(LucideIcons.x),
                        onPressed: () => setState(() => received = null),
                      ),
                    ),
                    for (final line in summary.lines)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(line),
                      ),
                  ],
                ],
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
