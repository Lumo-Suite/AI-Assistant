import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'agenda.dart';
import 'planner.dart';

class BatchSheet extends StatefulWidget {
  const BatchSheet({
    super.key,
    required this.initial,
    required this.date,
    required this.existing,
    required this.onSave,
  });
  final String initial;
  final DateTime date;
  final List<Entry> existing;
  final Future<bool> Function(List<Entry>) onSave;
  @override
  State<BatchSheet> createState() => _BatchSheetState();
}

class _BatchSheetState extends State<BatchSheet> {
  late final input = TextEditingController(text: widget.initial);
  late DateTime date = widget.date;
  final skipped = <String>{};
  List<Entry>? tasks;
  String? error;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty) preview();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void preview() {
    final parsed = planLines(taskLines(input.text), day(DateTime.now()), date);
    skipped.clear();
    tasks = parsed.isEmpty ? null : parsed;
    error = parsed.isEmpty ? '没有可添加的事项' : null;
  }

  Future<void> edit(int i) async {
    final item = tasks![i];
    final updated = await showModalBottomSheet<Entry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => Editor(initial: item.title, initialDate: item.date),
    );
    if (mounted && updated != null) {
      setState(
        () => tasks![i] = Entry(updated.title, updated.date, id: item.id),
      );
    }
  }

  Future<void> commit(List<Entry> items) async {
    setState(() => saving = true);
    final success = await widget.onSave(items);
    if (!mounted) return;
    if (success) {
      Navigator.pop(context, items);
    } else {
      setState(() {
        saving = false;
        error = '保存失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = tasks;
    final seen = widget.existing.map((e) => (e.date, e.title)).toSet();
    final duplicate = <String>{};
    final add = <Entry>[];
    if (list != null) {
      for (final e in list) {
        if (seen.contains((e.date, e.title))) {
          duplicate.add(e.id);
        } else if (!skipped.contains(e.id)) {
          seen.add((e.date, e.title));
          add.add(e);
        }
      }
    }
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 16 + inset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (list != null)
                  IconButton(
                    tooltip: '返回原文',
                    onPressed: saving
                        ? null
                        : () => setState(() {
                            tasks = null;
                            error = null;
                          }),
                    icon: const Icon(LucideIcons.chevronLeft),
                  ),
                Expanded(
                  child: Text(
                    list == null ? '批量添加' : '确认事项',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (list != null)
                  TextButton(
                    onPressed: saving
                        ? null
                        : () => setState(() {
                            if (add.isEmpty) {
                              skipped.clear();
                            } else {
                              skipped.addAll(list.map((e) => e.id));
                            }
                          }),
                    child: Text(add.isEmpty ? '全选' : '全不选'),
                  ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: saving ? null : () => Navigator.pop(context),
                  icon: const Icon(LucideIcons.x, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (list == null)
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      TextField(
                        controller: input,
                        autofocus: true,
                        minLines: 4,
                        maxLines: 9,
                        decoration: const InputDecoration(
                          hintText: '明天 核对酒店订单\n下周一 回复客户邮件',
                        ),
                      ),
                      DateActions(
                        date: date,
                        choose: (d) => setState(() => date = d),
                      ),
                    ],
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final e = list[i], used = duplicate.contains(e.id);
                    return ListTile(
                      horizontalTitleGap: 6,
                      leading: Checkbox(
                        value: !used && !skipped.contains(e.id),
                        onChanged: used || saving
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  skipped.remove(e.id);
                                } else {
                                  skipped.add(e.id);
                                }
                              }),
                      ),
                      title: Text(
                        e.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${e.date.year}年${label(e.date)}${used ? ' · 已重复' : ''}',
                      ),
                      trailing: const Icon(LucideIcons.pencil, size: 17),
                      onTap: saving ? null : () => edit(i),
                    );
                  },
                ),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 10),
            if (list == null)
              FilledButton.icon(
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  setState(preview);
                },
                icon: const Icon(LucideIcons.listChecks),
                label: const Text('预览事项'),
              )
            else
              FilledButton.icon(
                onPressed: saving || add.isEmpty ? null : () => commit(add),
                icon: const Icon(LucideIcons.check),
                label: Text('添加 ${add.length} 项'),
              ),
          ],
        ),
      ),
    );
  }
}
