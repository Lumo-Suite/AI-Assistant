import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';
import 'lab_report.dart';
import 'memory_store.dart';
import 'office.dart';
import 'planner.dart';

class LabPage extends StatefulWidget {
  const LabPage({
    super.key,
    this.store,
    this.member,
    this.initialFile,
    this.onReturn,
    this.isCurrent,
  });
  final FileMemoryStore? store;
  final String? member;
  final PlatformFile? initialFile;
  final ValueChanged<PlatformFile>? onReturn;
  final bool Function()? isCurrent;
  @override
  State<LabPage> createState() => _LabPageState();
}

class _LabPageState extends State<LabPage> {
  late final store =
      widget.store ?? DeviceMemoryStore(name: 'assistant.lab.v1');
  List<LabReport> reports = [];
  String? member;
  String? error;
  bool busy = false;
  bool get current => mounted && (widget.isCurrent?.call() ?? true);
  @override
  void initState() {
    super.initState();
    run(() async {
      if (widget.initialFile case final file?) await review(file);
    });
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
      if (!current) return;
      final rows = (await store.read()).map(LabReport.new).toList()
        ..sort((a, b) => b.record.date.compareTo(a.record.date));
      if (mounted) {
        setState(() {
          reports = rows;
          if (!rows.any((r) => r.member == member)) member = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
              ? e.message
              : '报告读取或保存失败，请检查原件与存储权限',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick() async {
    final onReturn = widget.onReturn;
    final picks = await FilePicker.pickFiles(type: FileType.any);
    if (picks.isEmpty) return;
    if (!current) {
      onReturn?.call(picks.single);
      return;
    }
    await review(picks.single);
  }

  Future<void> review(PlatformFile file) async {
    final size = await file.length();
    if (!current) return;
    if (size != null && (size < 1 || size > maxFileSize)) {
      throw const FormatException('请确认文件可读，大小在 10 MB 以内');
    }
    final bytes = await readLabFile(file.readAsByteStream(), () => current);
    if (!current) return;
    final text = await labText(file.name, bytes);
    if (!mounted || !current) return;
    final report = await Navigator.push<Memory>(
      context,
      MaterialPageRoute(
        builder: (_) => LabReview(
          name: file.name,
          bytes: bytes,
          text: text,
          member: widget.member,
        ),
      ),
    );
    if (report != null && current) {
      await store.attach(report, bytes);
      member = report.source;
    }
  }

  Future<void> change(Memory row, bool remove) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(remove ? '删除报告和原件？' : '导出未加密原件？'),
        content: Text('${row.source} · ${row.title}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(remove ? '确认删除' : '导出'),
          ),
        ],
      ),
    );
    if (!current || ok != true) return;
    if (remove) {
      await store.write(row, null);
    } else {
      final bytes = await store.original(row);
      if (current) {
        await FilePicker.saveFile(
          fileName: row.fileName!.replaceAll(
            RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
            '_',
          ),
          bytes: bytes,
        );
      }
    }
  }

  Widget measurement(LabReport r, LabValue v) {
    final prior = r.previous(v, reports);
    final history = r.history(v, reports);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${v.name} · ${v.value} ${v.unit}'),
      subtitle: Text(
        [
          '参考区间 ${v.lower} ~ ${v.upper}',
          if (prior != null)
            '${isoDay(prior.date)} · ${prior.value.value} ${v.unit}',
          if (history.isNotEmpty) '历年记录 · ${history.length} 次',
          if (v.outside) '超出报告参考区间，请联系专业医务人员复核',
        ].join('\n'),
      ),
      onTap: history.isEmpty
          ? null
          : () => showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              showDragHandle: true,
              builder: (context) => SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    Text(
                      '${r.member} · ${v.name}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    for (final item in [
                      (value: v, date: r.record.date),
                      ...history,
                    ])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${isoDay(item.date)} · ${item.value.value} ${item.value.unit}',
                        ),
                        subtitle: Text(
                          [
                            '参考区间 ${item.value.lower} ~ ${item.value.upper} ${item.value.unit}',
                            if (item.value.unit != v.unit) '单位不同，未换算',
                            if (item.value.outside) '超出报告参考区间，请联系专业医务人员复核',
                          ].join('\n'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
      trailing: v.outside
          ? Icon(
              LucideIcons.triangleAlert,
              color: Theme.of(context).colorScheme.error,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('体检报告'),
      actions: [
        IconButton(
          tooltip: '导入报告',
          onPressed: busy ? null : () => run(pick),
          icon: const Icon(LucideIcons.fileInput),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(
            onRefresh: () => run(() async {}),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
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
                if (!busy && reports.isEmpty && error == null)
                  const Center(child: Text('暂无报告')),
                if (widget.member != null)
                  Text(
                    widget.member!,
                    style: Theme.of(context).textTheme.titleMedium,
                  )
                else if (reports.isNotEmpty)
                  DropdownButton<String>(
                    isExpanded: true,
                    value: member,
                    hint: const Text('全部成员'),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('全部成员')),
                      for (final name in reports.map((r) => r.member).toSet())
                        DropdownMenuItem(
                          value: name,
                          child: Text(name, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: busy ? null : (v) => setState(() => member = v),
                  ),
                for (final r in reports.where(
                  (r) => member == null || r.member == member,
                ))
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    key: ValueKey(r.record.id),
                    title: Text('${r.member} · ${isoDay(r.record.date)}'),
                    subtitle: Text(r.record.title),
                    children: [
                      for (final v in r.values) measurement(r, v),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            tooltip: '导出原件',
                            icon: const Icon(LucideIcons.download),
                            onPressed: busy
                                ? null
                                : () => run(() => change(r.record, false)),
                          ),
                          IconButton(
                            tooltip: '删除报告',
                            icon: const Icon(LucideIcons.trash2),
                            onPressed: busy
                                ? null
                                : () => run(() => change(r.record, true)),
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class LabReview extends StatefulWidget {
  const LabReview({
    super.key,
    required this.name,
    required this.bytes,
    required this.text,
    this.member,
  });
  final String? member;
  final String name, text;
  final Uint8List bytes;
  @override
  State<LabReview> createState() => _LabReviewState();
}

class _LabReviewState extends State<LabReview> {
  late final lines = widget.text
      .split('\n')
      .where((s) => s.trim().isNotEmpty)
      .toList();
  late final parsed = lines.map(LabValue.parse).whereType<LabValue>().toList();
  late String content = parsed.map((v) => v.line).join('\n');
  late String owner = widget.member ?? '本人';
  String? error;
  DateTime? date;
  void save() {
    try {
      if (date == null) throw const FormatException('请确认报告日期');
      Navigator.pop(
        context,
        LabReport.create(
          owner: owner,
          date: date!,
          text: content,
          file: widget.name,
          bytes: widget.bytes,
        ),
      );
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('核对体检报告')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
            children: [
              if (widget.member != null)
                Text('成员 · $owner')
              else
                TextFormField(
                  initialValue: owner,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: '成员'),
                  onChanged: (v) => owner = v,
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(date == null ? '报告日期' : isoDay(date!)),
                trailing: const Icon(LucideIcons.calendarDays),
                onTap: () async {
                  final d = await chooseDay(
                    context,
                    date ?? day(DateTime.now()),
                  );
                  if (d != null && mounted) setState(() => date = d);
                },
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('识别原文 · ${lines.length - parsed.length} 行未提取'),
                children: [SelectableText(widget.text)],
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: content,
                minLines: 4,
                maxLines: 12,
                decoration: const InputDecoration(
                  labelText: '指标 数值 单位 参考范围',
                  hintText: '血红蛋白 132 g/L 115~150',
                ),
                onChanged: (s) => content = s,
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(LucideIcons.check),
                label: const Text('确认并保存'),
                onPressed: save,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
