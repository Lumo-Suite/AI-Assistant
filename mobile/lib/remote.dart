import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:uuid/uuid.dart';

import 'pairing.dart';
import 'transport_web.dart' if (dart.library.io) 'transport.dart';

class Conversation {
  final _items = <String, ({String question, String answer})>{};
  List<({String question, String answer})> get turns =>
      _items.values.toList().reversed.toList();
  void clear() => _items.clear();
  void add(Map<String, dynamic> snapshot) {
    if (snapshot['personal'] != true || snapshot['status'] != '已完成') return;
    final id = snapshot['taskId'];
    if (id is! String || _items.containsKey(id)) return;
    _items[id] = (
      question: snapshot['text'] as String,
      answer: snapshot['result'] as String,
    );
    if (_items.length > 50) _items.remove(_items.keys.first);
  }
}

class RemotePanel extends StatefulWidget {
  const RemotePanel({
    super.key,
    required this.draft,
    required this.saveResult,
    required this.splitResult,
  });
  final TextEditingController draft;
  final ValueChanged<String> saveResult, splitResult;
  @override
  State<RemotePanel> createState() => _RemotePanelState();
}

class _RemotePanelState extends State<RemotePanel> {
  Transport? client;
  final history = Conversation();
  Map<String, dynamic> state = {};
  String error = '';
  bool pairing = false, posting = false, polling = false;
  String? pendingId, pendingText;
  Timer? timer;
  void disconnect() {
    timer?.cancel();
    client?.close();
    client = null;
    state = {};
    history.clear();
    pairing = posting = polling = false;
    pendingId = pendingText = null;
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }

  Future<void> confirmDisconnect() async {
    final current = client;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('断开本机连接？'),
        content: const Text('手机上的本次对话记录将清除。电脑上的任务会继续运行。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('断开'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && client == current) {
      setState(() {
        disconnect();
        error = '';
      });
    }
  }

  Future<void> copyResult(String text) async {
    final feedback = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        feedback.showSnackBar(const SnackBar(content: Text('已复制结果')));
      }
    } catch (_) {
      if (mounted) {
        feedback.showSnackBar(const SnackBar(content: Text('无法复制，请选择文字手动复制')));
      }
    }
  }

  Future<void> connect(String input) async {
    if (client != null) return;
    try {
      final pair = Pairing.parse(input);
      final connection = Transport(pair);
      setState(() {
        client = connection;
        pairing = true;
        error = '';
      });
      try {
        await connection
            .post('pair', {'code': pair.code})
            .timeout(const Duration(minutes: 5));
        if (!mounted || client != connection) return;
        setState(() => pairing = false);
        timer = Timer.periodic(
          const Duration(seconds: 3),
          (_) => request('status'),
        );
        await request('status');
      } catch (e) {
        if (!mounted || client != connection) return;
        setState(() {
          disconnect();
          error = e is RemoteError ? e.message : '配对失败，请检查网络和桌面配对码';
        });
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> scan() async {
    bool accepted = false;
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('扫描配对码')),
          body: MobileScanner(
            onDetect: (capture) {
              final value = capture.barcodes.firstOrNull?.rawValue;
              if (!accepted && value != null && ctx.mounted) {
                accepted = true;
                Navigator.pop(ctx, value);
              }
            },
          ),
        ),
      ),
    );
    if (code != null && mounted) await connect(code);
  }

  Future<void> manual() async {
    String value = '';
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('配对链接'),
        content: TextField(
          autofocus: true,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (v) => value = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, value),
            child: const Text('配对'),
          ),
        ],
      ),
    );
    if (code != null && mounted) await connect(code);
  }

  Future<void> request(String path, [Map<String, dynamic>? data]) async {
    final connection = client;
    final poll = path == 'status';
    if (connection == null || pairing || posting || poll && polling) return;
    final previous = state;
    final previousError = error;
    if (poll) {
      polling = true;
    } else {
      setState(() => posting = true);
    }
    try {
      final result = await connection
          .post(path, data ?? {'revision': state['revision'] ?? -1})
          .timeout(const Duration(seconds: 12));
      if (!mounted || client != connection || poll && posting) return;
      if (result['unchanged'] != true &&
          (result['revision'] as int) >= (state['revision'] ?? -1)) {
        state = result;
        history.add(state);
        if (pendingId != null && pendingId == state['taskId']) {
          if (widget.draft.text.trim() == pendingText) widget.draft.clear();
          pendingId = pendingText = null;
        }
      }
      error = '';
    } catch (e) {
      if (!mounted || client != connection || poll && posting) return;
      if (e is RemoteError) {
        error = e.message;
        if (e.expired) {
          setState(disconnect);
        }
      } else {
        error = '网络中断，正在重连';
      }
    } finally {
      if (mounted && client == connection) {
        if (poll) {
          polling = false;
        } else {
          posting = false;
        }
        if (!poll || previous != state || previousError != error) {
          setState(() {});
        }
      }
    }
  }

  Widget resultActions(String text, {bool previous = false}) {
    void save(ValueChanged<String> action) {
      if (previous) Navigator.of(context).pop();
      action(text);
    }

    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: '复制结果',
          onPressed: () => copyResult(text),
          icon: const Icon(LucideIcons.copy, size: 18),
        ),
        TextButton.icon(
          onPressed: () => save(widget.saveResult),
          icon: const Icon(LucideIcons.calendarPlus, size: 17),
          label: const Text('整段保存'),
        ),
        TextButton.icon(
          onPressed: () => save(widget.splitResult),
          icon: const Icon(LucideIcons.listChecks, size: 17),
          label: const Text('拆成待办'),
        ),
      ],
    );
  }

  void showHistory() {
    final turns = history.turns;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .82,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '本次问答 · ${turns.length}',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(LucideIcons.x),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
                  itemCount: turns.length,
                  separatorBuilder: (_, _) => const Divider(height: 24),
                  itemBuilder: (_, i) {
                    final turn = turns[i];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SelectableText(
                          turn.question,
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            color: Theme.of(ctx).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SelectableText(turn.answer),
                        resultActions(turn.answer, previous: true),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void submit(bool test) {
    final text = test ? null : widget.draft.text.trim();
    if (text != null && (text.isEmpty || text.length > 8000)) {
      setState(() => error = '请输入 1 至 8000 字的任务');
      return;
    }
    if (pendingId == null || pendingText != text) {
      pendingId = const Uuid().v4();
      pendingText = text;
    }
    request(test ? 'verify' : 'start', {'id': pendingId, 'text': ?text});
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    final personal = state['personal'] == true;
    final busy = ['等待审批', '执行中', '测试中', '等待 Mac 确认'].contains(state['status']);
    final review = state['review'];
    final camera = [
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    ].contains(defaultTargetPlatform);
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 60),
      children: [
        if (client == null) ...[
          const ListTile(
            leading: Icon(LucideIcons.monitorSmartphone),
            title: Text('未连接'),
            subtitle: Text('局域网 · 私人网络'),
          ),
          if (camera)
            FilledButton.icon(
              onPressed: scan,
              icon: const Icon(LucideIcons.scanLine),
              label: const Text('扫描配对码'),
            ),
          TextButton(onPressed: manual, child: const Text('输入配对链接')),
        ] else ...[
          ListTile(
            title: Text(state['project'] ?? '等待电脑批准'),
            leading: Icon(
              personal ? LucideIcons.sparkles : LucideIcons.monitorSmartphone,
              color: colors.primary,
            ),
            subtitle: Text(state['status'] ?? (pairing ? '配对中' : '正在获取状态')),
            trailing: IconButton(
              tooltip: '断开本机连接',
              icon: const Icon(LucideIcons.unplug),
              onPressed: confirmDisconnect,
            ),
          ),
          if (personal && history.turns.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: showHistory,
                icon: const Icon(LucideIcons.history, size: 18),
                label: Text('本次问答 · ${history.turns.length}'),
              ),
            ),
          if (pairing || busy) const LinearProgressIndicator(),
        ],
        if (error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(error, style: TextStyle(color: colors.error)),
                ),
                if (client != null && !pairing)
                  IconButton(
                    tooltip: '刷新状态',
                    icon: const Icon(LucideIcons.rotateCcw, size: 18),
                    onPressed: () => request('status'),
                  ),
              ],
            ),
          ),
        if (state.isNotEmpty) ...[
          if (state['text'] != '')
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SelectableText(
                state['text'],
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          if (state['steps'].isNotEmpty)
            Text(
              (state['steps'] as List).reversed
                  .take(4)
                  .toList()
                  .reversed
                  .join('\n'),
            ),
          if (review != null) ...[
            const Divider(),
            Text(
              review['path'],
              style: Theme.of(context).textTheme.titleMedium,
            ),
            SelectableText(
              review['diff'],
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            Wrap(
              spacing: 12,
              children: [
                for (final allow in [false, true])
                  OutlinedButton(
                    onPressed: posting
                        ? null
                        : () => request('review', {
                            'id': review['id'],
                            'allow': allow,
                          }),
                    child: Text(allow ? '允许本次写入' : '拒绝'),
                  ),
              ],
            ),
          ],
          if (busy)
            TextButton(
              onPressed: posting
                  ? null
                  : () => request('cancel', {'id': state['taskId']}),
              child: const Text('取消任务'),
            ),
          if (state['result'] != '') ...[
            const Divider(),
            SelectableText(state['result']),
            resultActions(state['result']),
          ],
          if (state['changes'].isNotEmpty)
            Text("已写入 · ${state['changes'].join('、')}"),
          if (state['verification'] != '')
            SelectableText(state['verification']),
        ],
        const SizedBox(height: 18),
        TextField(
          controller: widget.draft,
          decoration: InputDecoration(
            labelText: state.isEmpty
                ? '本机草稿'
                : personal
                ? '问题'
                : '项目任务',
            alignLabelWithHint: true,
          ),

          minLines: 3,
          maxLines: 8,
          maxLength: 8000,
        ),
        if (state.isNotEmpty && !busy) ...[
          FilledButton.icon(
            onPressed: posting ? null : () => submit(false),
            icon: const Icon(LucideIcons.send, size: 18),
            label: Text(personal ? '发送给助理' : '提交任务'),
          ),
          if (!personal)
            TextButton(
              onPressed: posting ? null : () => submit(true),
              child: const Text('请求电脑运行项目测试'),
            ),
        ],
      ],
    );
  }
}
