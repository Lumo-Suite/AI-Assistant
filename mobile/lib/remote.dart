import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:uuid/uuid.dart';

import 'pairing.dart';
import 'build_feed.dart';
import 'github_page.dart';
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
    this.createClient,
    this.buildFeed,
    this.onBuildFailure,
  });
  final BuildFeed? buildFeed;
  final VoidCallback? onBuildFailure;
  final RemoteClient Function(Pairing)? createClient;
  final TextEditingController draft;
  final ValueChanged<String> saveResult, splitResult;
  @override
  State<RemotePanel> createState() => _RemotePanelState();
}

class _Computer {
  final draft = TextEditingController();
  String project = '未连接', address = '', status = '';
}

class _RemotePanelState extends State<RemotePanel> {
  final computers = [_Computer()];
  late _Computer selected = computers.first;
  @override
  void initState() {
    super.initState();
    fromHome();
    widget.draft.addListener(fromHome);
    selected.draft.addListener(toHome);
  }

  void fromHome() {
    if (selected.draft.text != widget.draft.text) {
      selected.draft.value = widget.draft.value;
    }
  }

  void toHome() {
    if (widget.draft.text != selected.draft.text) {
      widget.draft.value = selected.draft.value;
    }
  }

  @override
  void dispose() {
    widget.draft.removeListener(fromHome);
    for (final c in computers) {
      c.draft.dispose();
    }
    super.dispose();
  }

  void select(_Computer c) {
    FocusScope.of(context).unfocus();
    selected.draft.removeListener(toHome);
    setState(() {
      if (!computers.contains(c)) computers.add(c);
      selected = c;
    });
    selected.draft.addListener(toHome);
    toHome();
  }

  void remove(_Computer c) {
    if (computers.length == 1) return;
    if (c == selected) select(computers.firstWhere((other) => other != c));
    setState(() => computers.remove(c));
    WidgetsBinding.instance.addPostFrameCallback((_) => c.draft.dispose());
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<_Computer>(
                    value: selected,
                    isExpanded: true,
                    onChanged: (c) {
                      if (c != null) select(c);
                    },
                    items: [
                      for (final (i, c) in computers.indexed)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            [
                              '${i + 1} · ${c.project}',
                              if (c.address.isNotEmpty) c.address,
                              if (c.status.isNotEmpty) c.status,
                            ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (computers.length > 1 && selected.address.isEmpty)
                IconButton(
                  tooltip: '移除未连接设备',
                  onPressed: () async {
                    final c = selected;
                    if (c.draft.text.isNotEmpty &&
                        await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('移除设备并丢弃草稿？'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('确认移除'),
                                  ),
                                ],
                              ),
                            ) !=
                            true) {
                      return;
                    }
                    if (mounted && c.address.isEmpty) remove(c);
                  },
                  icon: const Icon(LucideIcons.x),
                ),
              IconButton(
                tooltip: '添加电脑',
                icon: const Icon(LucideIcons.plus),
                onPressed: () => select(_Computer()),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: computers.indexOf(selected),
            children: [
              for (final c in computers)
                _ComputerPane(
                  key: ObjectKey(c),
                  computer: c,
                  panel: widget,
                  changed: () {
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ComputerPane extends StatefulWidget {
  const _ComputerPane({
    super.key,
    required this.computer,
    required this.panel,
    required this.changed,
  });
  final _Computer computer;
  final RemotePanel panel;
  final VoidCallback changed;
  TextEditingController get draft => computer.draft;
  ValueChanged<String> get saveResult => panel.saveResult;
  ValueChanged<String> get splitResult => panel.splitResult;
  @override
  State<_ComputerPane> createState() => _ComputerPaneState();
}

class _ComputerPaneState extends State<_ComputerPane> {
  RemoteClient? client;
  String device = '';
  void describe() {
    widget.computer.project =
        state['project'] ?? (client == null ? '未连接' : '配对中');
    widget.computer.status = error.isEmpty ? (state['status'] ?? '') : '连接异常';
    widget.changed();
  }

  final history = Conversation();
  Map<String, dynamic> state = {};
  String error = '';
  bool pairing = false, posting = false, polling = false;
  String? pendingId, pendingText, pendingTarget;
  Timer? timer;
  void disconnect() {
    widget.panel.buildFeed?.disconnect(device);
    device = '';
    timer?.cancel();
    client?.close();
    client = null;
    widget.computer.address = '';
    state = {};
    history.clear();
    pairing = posting = polling = false;
    pendingId = pendingText = pendingTarget = null;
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
        describe();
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
      final connection =
          widget.panel.createClient?.call(pair) ?? Transport(pair);
      setState(() {
        client = connection;
        device = pair.fingerprint;
        widget.computer.address = Uri.parse(pair.origin).authority;
        pairing = true;
        error = '';
        describe();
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
          describe();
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
        if (pendingId != null &&
            (pendingId == state['taskId'] ||
                [
                  ...queue,
                  ...recent,
                ].any((job) => job['taskId'] == pendingId))) {
          if (widget.draft.text.trim() == pendingText) widget.draft.clear();
          pendingId = pendingText = pendingTarget = null;
        }
      }
      if (widget.panel.buildFeed?.update(device, state, DateTime.now()) ==
          true) {
        widget.panel.onBuildFailure?.call();
      }
      error = '';
    } catch (e) {
      if (!mounted || client != connection || poll && posting) return;
      widget.panel.buildFeed?.disconnect(device);
      if (e is RemoteError) {
        error = e.message;
        if (e.expired) {
          setState(() {
            disconnect();
            describe();
          });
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
          describe();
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

  Future<void> webTable() async {
    final current = client;
    final form = GlobalKey<FormState>();
    var url = '', index = 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('网页表格转 CSV'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '公开 HTTPS 网址',
                  hintText: 'https://example.org/report',
                ),
                onChanged: (v) => url = v.trim(),
                validator: (_) {
                  final uri = Uri.tryParse(url);
                  return uri == null ||
                          uri.scheme != 'https' ||
                          !uri.host.contains('.') ||
                          uri.userInfo.isNotEmpty ||
                          uri.hasQuery ||
                          uri.hasFragment ||
                          uri.port != 443 ||
                          url.length > 1500
                      ? '请核对网址，不能含查询参数'
                      : null;
                },
              ),
              TextFormField(
                initialValue: '1',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '表格序号'),
                onChanged: (v) => index = int.tryParse(v) ?? 0,
                validator: (_) =>
                    index < 1 || index > 100 ? '请输入 1 至 100' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('申请导出表格'),
          ),
        ],
      ),
    );
    if (ok == true && mounted && client == current) await sendTable(url, index);
  }

  Future<void> sendTable(String url, int index) async {
    final target = 'table:$index:$url';
    if (pendingId == null || pendingTarget != target) {
      pendingId = const Uuid().v4();
      pendingTarget = target;
      pendingText = null;
    }
    await request('table', {
      'url': url,
      'index': index,
      'id': pendingId,
      'enqueue': true,
    });
  }

  void submit(bool test, {String? target}) {
    final text = test || target != null ? null : widget.draft.text.trim();
    if (text != null && (text.isEmpty || text.length > 8000)) {
      setState(() => error = '请输入 1 至 8000 字的任务');
      return;
    }
    if (pendingId == null || pendingText != text || pendingTarget != target) {
      pendingId = const Uuid().v4();
      pendingText = text;
      pendingTarget = target;
    }
    request(
      target != null
          ? 'build'
          : test
          ? 'verify'
          : 'start',
      {'target': ?target, 'id': pendingId, 'text': ?text, 'enqueue': true},
    );
  }

  List<Map<String, dynamic>> get queue =>
      (state['queue'] as List? ?? const []).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get recent =>
      (state['recent'] as List? ?? const []).cast<Map<String, dynamic>>();

  Iterable<String> artifacts(Map<String, dynamic> job) sync* {
    for (final a in job['artifacts'] ?? const []) {
      yield "${a['path']} · ${a['bytes']} B\nSHA-256 · ${a['sha256']}";
    }
  }

  Future<void> retry(Map<String, dynamic> job) async {
    final test = job['type'] == 'verify';
    final current = client;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重新提交至 ${state['project']}？'),
        content: Text(
          [
            widget.computer.address,
            job['text'],
            if ((job['changes'] as List).isNotEmpty)
              '此前已写入 · ${job['changes'].join('、')}',
          ].join('\n'),
        ),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            icon: const Icon(LucideIcons.rotateCcw),
            onPressed: () => Navigator.pop(ctx, true),
            label: const Text('重新提交'),
          ),
        ],
      ),
    );
    if (!mounted ||
        current != client ||
        confirmed != true ||
        pendingId != null) {
      return;
    }
    if (job['type'] == 'table') {
      await sendTable(job['url'], job['index']);
      return;
    }
    if (job['type'] == 'build') {
      submit(false, target: job['target']);
      return;
    }
    pendingId = const Uuid().v4();
    pendingText = test ? null : job['text'];
    await request(test ? 'verify' : 'start', {
      'id': pendingId,
      if (!test) 'text': pendingText,
      'enqueue': true,
    });
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    final personal = state['personal'] == true;
    final busy = [
      '等待审批',
      '执行中',
      '测试中',
      '构建中',
      '等待 Mac 确认',
    ].contains(state['status']);
    final builds = Map<String, String>.from(state['builds'] ?? {});
    final review = state['review'];
    final camera = [
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
    ].contains(defaultTargetPlatform);
    final colors = Theme.of(context).colorScheme;
    return ListView(
      key: ObjectKey(widget.computer),
      primary: false,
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
          if (!personal && state['github'] == true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(LucideIcons.gitBranch),
                label: const Text('GitHub 协作'),
                onPressed: () {
                  final paired = client;
                  if (paired == null) return;
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GithubPage(client: paired),
                    ),
                  );
                },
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
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('执行日志 · ${state['steps'].length}'),
              subtitle: Text(
                state['steps'].last,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              children: [SelectableText((state['steps'] as List).join('\n'))],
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
          for (final info in artifacts(state)) SelectableText(info),
          for (final (i, job) in queue.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                '排队 ${i + 1} · ${job['text']}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: '取消排队',
                icon: const Icon(LucideIcons.x),
                onPressed: posting
                    ? null
                    : () => request('cancel', {'id': job['taskId']}),
              ),
            ),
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
        if (state.isNotEmpty &&
            (!busy ||
                !personal &&
                    state.containsKey('queue') &&
                    queue.length < 10)) ...[
          FilledButton.icon(
            onPressed: posting ? null : () => submit(false),
            icon: const Icon(LucideIcons.send, size: 18),
            label: Text(
              personal
                  ? '发送给助理'
                  : busy
                  ? '加入队列'
                  : '提交任务',
            ),
          ),
          if (!personal)
            TextButton(
              onPressed: posting ? null : () => submit(true),
              child: Text(busy ? '排队运行项目测试' : '请求电脑运行项目测试'),
            ),
          if (!personal && state['tables'] == true)
            OutlinedButton.icon(
              icon: const Icon(LucideIcons.table2),
              label: const Text('网页表格转 CSV'),
              onPressed: posting ? null : webTable,
            ),
          if (!personal && builds.isNotEmpty)
            for (final item in builds.entries)
              OutlinedButton.icon(
                icon: const Icon(LucideIcons.package),
                label: Text('${busy ? "排队构建" : "申请构建"} · ${item.value}'),
                onPressed: posting
                    ? null
                    : () => submit(false, target: item.key),
              ),
        ],
        if (recent.isNotEmpty)
          ExpansionTile(
            title: Text('本次任务 · ${recent.length}'),
            tilePadding: EdgeInsets.zero,
            children: [
              for (final job in recent)
                ExpansionTile(
                  key: ValueKey(job['taskId']),
                  title: Text(
                    job['text'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    "${job['status']} · ${DateTime.fromMillisecondsSinceEpoch(job['ended']).toString().substring(0, 19)}",
                  ),
                  tilePadding: EdgeInsets.zero,
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(
                      [
                            job['text'],
                            ...job['steps'],
                            job['result'],
                            job['verification'],
                            ...artifacts(job),
                            ...job['changes'],
                          ]
                          .whereType<String>()
                          .where((s) => s.isNotEmpty)
                          .join('\n'),
                    ),
                    if ([
                      '失败',
                      '构建失败',
                      '测试失败',
                      '未执行测试',
                      '已取消',
                    ].contains(job['status']))
                      TextButton.icon(
                        icon: const Icon(LucideIcons.rotateCcw),
                        onPressed:
                            posting || pendingId != null || queue.length >= 10
                            ? null
                            : () => retry(job),
                        label: const Text('重试任务'),
                      ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}
