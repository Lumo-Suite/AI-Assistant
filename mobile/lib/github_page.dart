import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import 'pairing.dart';

typedef _Json = Map<String, dynamic>;
typedef _Request = Future<_Json> Function(_Json);

class GithubPage extends StatefulWidget {
  const GithubPage({super.key, required this.client});
  final RemoteClient client;
  @override
  State<GithubPage> createState() => _GithubPageState();
}

String _error(Object e) => e is RemoteError ? e.message : '连接中断，结果未确认，请先刷新仓库';

class _GithubPageState extends State<GithubPage> {
  _Json? data;
  _Json? site;
  List? runs;
  String? submitted;
  bool uncertain = false;
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<_Json> request(_Json args) =>
      widget.client.post('github', args).timeout(const Duration(minutes: 4));
  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await request({'op': 'list'});
      if (mounted) {
        setState(() {
          data = result;
          site = null;
          runs = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = _error(e);
          data = null;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> actions(String op, [_Json? run]) async {
    if (busy ||
        data == null ||
        (op == 'deploy' && (site == null || uncertain))) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
      if (op == 'site') site = null;
    });
    try {
      final result = await request({
        'op': op,
        'repo': data!['repo'],
        if (op == 'watch') ...{
          'runId': run!['id'],
          'enabled': run['watching'] != true,
        },
        if (op == 'deploy') ...{...site!, 'id': const Uuid().v4()},
      });
      if (!mounted) return;
      setState(() {
        if (op == 'site') site = result;
        if (op == 'runs') {
          runs = result['runs'];
          uncertain = false;
        }
        if (op == 'watch') run!['watching'] = result['watching'];
        if (op == 'deploy') {
          submitted = result['url'];
          site = null;
          runs = null;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = _error(e);
          if (op == 'deploy' &&
              (e is! RemoteError || e.expired || e.message.contains('结果不确定'))) {
            uncertain = true;
            site = null;
            error = '发布结果不确定，请查看运行记录';
          }
          if (e is RemoteError && e.expired) data = null;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit(String op, [_Json? pull]) async {
    if (busy) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _Change(request: request, op: op, repo: data!, pull: pull),
      ),
    );
    if (saved == true && mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final repo = data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('GitHub'),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.refreshCw),
            tooltip: '刷新仓库',
            onPressed: busy ? null : load,
          ),
        ],
      ),
      bottomNavigationBar: error == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              children: [
                if (busy) ...[
                  const LinearProgressIndicator(),
                  const Text('正在连接 Mac 与 GitHub'),
                ],
                if (repo != null) ...[
                  Text(
                    repo['repo'],
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text('默认分支 · ${repo['base']}'),
                  for (final limit in repo['limits'] ?? const []) Text(limit),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(LucideIcons.circleDot),
                        onPressed: busy ? null : () => edit('issue'),
                        label: const Text('新建 Issue'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(LucideIcons.gitBranch),
                        onPressed: busy ? null : () => edit('branch'),
                        label: const Text('新建分支'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(LucideIcons.gitPullRequest),
                        onPressed: busy ? null : () => edit('pull'),
                        label: const Text('草稿 PR'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(LucideIcons.activity),
                        onPressed: busy ? null : () => actions('runs'),
                        label: Text(runs == null ? '查看运行' : '刷新运行'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(LucideIcons.rocket),
                        onPressed: busy || uncertain
                            ? null
                            : () => actions('site'),
                        label: const Text('预览网站发布'),
                      ),
                    ],
                  ),
                  if (submitted != null) SelectableText('已提交发布任务\n$submitted'),
                  if (site != null) ...[
                    SelectableText(
                      "${site!['url']} · ${site!['public'] == true ? '对外公开' : '按 Pages 设置'}\n覆盖现有网站 · public/ · ${site!['branch']}\n${site!['sha']}",
                    ),
                    FilledButton.icon(
                      icon: const Icon(LucideIcons.rocket),
                      label: const Text('申请发布'),
                      onPressed: busy || uncertain
                          ? null
                          : () => actions('deploy'),
                    ),
                  ],
                  if (runs != null) ...[
                    Text('最近运行 · ${runs!.length} / 上限 20'),
                    for (final r in runs!)
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(r['name']),
                        subtitle: Text(
                          "${r['state']}${r['watching'] == true ? ' · 监控中' : ''}",
                        ),
                        children: [
                          SelectableText(
                            "${r['branch']} · ${r['sha']}\n${r['updated']}\n${r['url']}",
                          ),
                          if (r['completed'] != true)
                            TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => actions('watch', r),
                              icon: Icon(
                                r['watching'] == true
                                    ? LucideIcons.bellOff
                                    : LucideIcons.bell,
                              ),
                              label: Text(
                                r['watching'] == true ? '停止监控' : '监控至结束',
                              ),
                            ),
                        ],
                      ),
                  ],
                  const Divider(),
                  Text(
                    '开放的 PR · ${repo['pulls'].length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final p in repo['pulls'])
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text("#${p['number']} · ${p['title']}"),
                      subtitle: Text(
                        "${p['author']} · ${p['head']} → ${p['base']}",
                      ),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: busy ? null : () => edit('comment', p),
                    ),
                  const Divider(),
                  Text(
                    '开放的 Issue · ${repo['issues'].length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final issue in repo['issues'])
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text("#${issue['number']} · ${issue['title']}"),
                      subtitle: Text(issue['author']),
                      children: [SelectableText(issue['body'])],
                    ),
                  const Divider(),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text("远端分支 · ${repo['branches'].length}"),
                    children: [
                      for (final ref in repo['branches'])
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(ref['name']),
                          subtitle: SelectableText(ref['sha']),
                        ),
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

class _Change extends StatefulWidget {
  const _Change({
    required this.request,
    required this.op,
    required this.repo,
    this.pull,
  });
  final _Request request;
  final String op;
  final _Json repo;
  final _Json? pull;
  @override
  State<_Change> createState() => _ChangeState();
}

class _ChangeState extends State<_Change> {
  String title = '', body = '', name = 'codex/';
  late final refs = <String, String>{
    for (final b in widget.repo['branches']) b['name']: b['sha'],
  };
  late String? base = refs.containsKey(widget.repo['base'])
      ? widget.repo['base']
      : null;
  String? head, error;
  _Json? diff, receipt;
  bool uncertain = false;
  bool busy = false;
  String get op => widget.op;
  @override
  void initState() {
    super.initState();
    if (op == 'comment') readDiff();
  }

  Future<void> readDiff() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.request({
        'op': 'diff',
        'repo': widget.repo['repo'],
        'number': widget.pull!['number'],
        'sha': widget.pull!['sha'],
      });
      if (mounted) setState(() => diff = result);
    } catch (e) {
      if (mounted) setState(() => error = _error(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (busy) return;
    final input = {
      'op': op,
      'id': const Uuid().v4(),
      'repo': widget.repo['repo'],
      if (op == 'comment') ...{
        'number': diff!['number'],
        'sha': diff!['sha'],
        'baseSha': diff!['baseSha'],
      },
      if (op == 'branch') 'name': name.trim(),
      if (op == 'branch' || op == 'pull') ...{
        'base': base,
        'baseSha': refs[base],
      },
      if (op == 'pull') ...{'head': head, 'sha': refs[head]},
      if (op == 'issue' || op == 'pull') 'title': title.trim(),
      if (op != 'branch') 'body': body.trim(),
    };
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.request(input);
      if (mounted) setState(() => receipt = result);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = _error(e);
          uncertain =
              e is! RemoteError || e.expired || e.message.contains('结果不确定');
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget branch(String label, String? current, ValueChanged<String?> set) =>
      DropdownButtonFormField<String>(
        decoration: InputDecoration(labelText: label),
        initialValue: current,
        isExpanded: true,
        items: [
          for (final name in refs.keys)
            DropdownMenuItem(
              value: name,
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: busy ? null : (v) => setState(() => set(v)),
      );
  @override
  Widget build(BuildContext context) {
    final label = const {
      'issue': '新建 Issue',
      'branch': '新建远端分支',
      'pull': '草稿 PR',
      'comment': '审查意见',
    }[op]!;
    final ready = switch (op) {
      'branch' =>
        base != null && name.trim().isNotEmpty && !name.trim().endsWith('/'),
      'pull' =>
        base != null && head != null && head != base && title.trim().isNotEmpty,
      'comment' => diff != null && body.trim().isNotEmpty,
      _ => title.trim().isNotEmpty,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(label),
        leading: BackButton(
          onPressed: () => Navigator.pop(context, receipt != null || uncertain),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.repo['repo'],
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (receipt != null) ...[
                  Text("${receipt!['action']}成功"),
                  SelectableText(receipt!['url']),
                ] else ...[
                  if (op == 'comment') ...[
                    Text(
                      "#${widget.pull!['number']} · ${widget.pull!['title']}",
                    ),
                    SelectableText(widget.pull!['sha']),
                    if (diff != null) ...[
                      Text("文件 · ${diff!['files'].length}/${diff!['total']}"),
                      for (final f in diff!['files'])
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(f['name']),
                          subtitle: Text(
                            "${f['status']} · +${f['additions']} −${f['deletions']}",
                          ),
                          children: [
                            SelectableText(
                              f['patch'],
                              style: const TextStyle(fontFamily: 'monospace'),
                            ),
                            if (f['partial']) const Text('文件差异不完整'),
                          ],
                        ),
                    ] else if (!busy)
                      TextButton.icon(
                        onPressed: readDiff,
                        icon: const Icon(LucideIcons.refreshCw),
                        label: const Text('重新读取差异'),
                      ),
                  ],
                  if (op == 'pull') ...[
                    branch('来源分支', head, (v) => head = v),
                    const SizedBox(height: 12),
                  ],
                  if (op == 'branch' || op == 'pull') ...[
                    branch(
                      op == 'branch' ? '基于分支' : '目标分支',
                      base,
                      (v) => base = v,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (op == 'branch')
                    TextFormField(
                      enabled: !busy,
                      initialValue: name,
                      maxLength: 120,
                      decoration: const InputDecoration(labelText: '新分支名称'),
                      onChanged: (v) => setState(() => name = v),
                    )
                  else ...[
                    if (op != 'comment')
                      TextField(
                        enabled: !busy,
                        maxLength: 200,
                        decoration: const InputDecoration(labelText: '标题'),
                        onChanged: (v) => setState(() => title = v),
                      ),
                    TextField(
                      enabled: !busy,
                      minLines: 4,
                      maxLines: 10,
                      maxLength: 4000,
                      decoration: InputDecoration(
                        labelText: op == 'comment' ? '审查意见' : '说明',
                      ),
                      onChanged: (v) => setState(() => body = v),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (uncertain)
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(LucideIcons.refreshCw),
                  label: const Text('返回仓库核对'),
                )
              else if (receipt != null)
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(LucideIcons.check),
                  label: const Text('完成'),
                )
              else
                FilledButton.icon(
                  icon: const Icon(LucideIcons.send),
                  label: Text(busy ? '等待 Mac 响应' : '提交给 Mac 审批'),
                  onPressed: busy || !ready ? null : submit,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
