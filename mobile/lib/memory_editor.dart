import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'activity_editor.dart';
import 'agenda.dart';
import 'career.dart';
import 'career_page.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'office_export.dart';
import 'office.dart';
import 'purchase_terms.dart';
import 'life_history.dart';
import 'planner.dart';
import 'project_page.dart';
import 'project_plan.dart';

class MemoryEditor extends StatefulWidget {
  const MemoryEditor({
    super.key,
    required this.save,
    this.record,
    this.seed,
    this.files,
  });
  final FileMemoryStore? files;
  final Memory? record, seed;
  final Future<void> Function(Memory? before, Memory? after) save;
  @override
  State<MemoryEditor> createState() => _MemoryEditorState();
}

class _MemoryEditorState extends State<MemoryEditor> {
  late final old = widget.record ?? widget.seed;
  late Subject subject = old?.subject ?? Subject.preference;
  late String title = old?.title ?? '',
      body = old?.body ?? '',
      reason = old?.reason ?? '',
      source = old?.source ?? '';
  late bool allowed = old?.allowed ?? true;
  late bool reminderOnly = old?.reminderOnly ?? false;
  late bool archived = old?.archived ?? false;
  late final deadlines = [...?old?.deadlines];
  late final activities = [...?old?.activities];
  late DateTime date = old?.date ?? day(DateTime.now());
  String? error;
  bool busy = false;
  ({Memory meta, Uint8List bytes})? receipt;
  Future<void> pickReceipt() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await FilePicker.pickFiles(type: FileType.any);
      if (!mounted || result.isEmpty) return;
      final file = result.single;
      if ((await file.length() ?? 0) > maxFileSize) {
        throw const FormatException('文件超过 10 MB');
      }
      final bytes = await file.readAsBytes();
      final meta = privateOriginal(bytes);
      if (mounted) setState(() => receipt = (meta: meta, bytes: bytes));
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '凭证读取失败');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> planProject() async {
    final result = await Navigator.push<List<Deadline>>(
      context,
      MaterialPageRoute(
        builder: (_) => ProjectPage(body: body, existing: deadlines),
      ),
    );
    if (mounted && result != null) setState(() => deadlines.addAll(result));
  }

  void reportProject() {
    final report = projectReport(title, source, deadlines, DateTime.now());
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('进度报告'),
        content: SingleChildScrollView(child: SelectableText(report)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> matchJob() async {
    if (body.trim().isEmpty) {
      setState(() => error = '请先填写或导入简历正文');
      return;
    }
    final result = await Navigator.push<JobReview>(
      context,
      MaterialPageRoute(
        builder: (_) => CareerPage(
          resume: body.trim(),
          name: title.trim().isEmpty ? '简历' : title.trim(),
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      error = null;
      final item = result.history;
      if (!activities.any(
        (e) =>
            e.kind == item.kind &&
            e.date == item.date &&
            e.detail == item.detail,
      )) {
        activities.add(item);
      }
      final next = result.follow;
      if (next != null &&
          !deadlines.any((e) => e.action == next.action && e.due == next.due)) {
        deadlines.add(next);
      }
    });
  }

  Memory draft() => Memory(
    id: old?.id,
    created: old?.created,
    subject: subject,
    date: date,
    title: title.trim(),
    body: body.trim(),
    reason: reason.trim(),
    source: source.trim(),
    allowed: allowed,
    reminderOnly: reminderOnly && deadlines.isNotEmpty,
    archived: archived,
    fileName: old?.fileName ?? receipt?.meta.fileName,
    digest: old?.digest ?? receipt?.meta.digest,
    deadlines: List.unmodifiable(deadlines),
    activities: List.unmodifiable(activities),
  );
  Future<void> export(String ext) async {
    if (busy) return;
    try {
      final original = ext == 'original';
      if (original ||
          subject.protectedFile ||
          old?.subject.protectedFile == true) {
        final approved = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(original ? '另存未加密原件？' : '导出未加密正文？'),
            content: const Text('导出的文件将脱离本机资料库保护，所选位置可能同步至云端。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('继续导出'),
              ),
            ],
          ),
        );
        if (!mounted || approved != true) return;
      }
      setState(() {
        busy = true;
        error = null;
      });
      final bytes = original
          ? await widget.files!.original(widget.record!)
          : await exportDocument(draft(), ext);
      if (!mounted) return;
      final name = original ? widget.record!.fileName! : '${title.trim()}.$ext';
      final file = await FilePicker.saveFile(
        fileName: name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_'),
        bytes: bytes,
      );
      if (mounted && file != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('文件已导出')));
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '导出失败，请检查存储空间与文件权限');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit({bool remove = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final next = remove ? null : draft();
      if (receipt != null && next != null) {
        await widget.files!.attach(next, receipt!.bytes, before: widget.record);
      } else {
        await widget.save(widget.record, next);
      }
      if (mounted) Navigator.pop(context, true);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '保存失败，请检查本机存储');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> deadline([Deadline? item]) async {
    final family = subject == Subject.family || subject == Subject.pet;
    var task =
        item?.task ??
        (family
            ? (subject == Subject.pet
                  ? FamilyTask.supplies
                  : FamilyTask.schedule)
            : null);
    var assignee = item?.assignee ?? '';
    var action = item?.action ?? '',
        due = item?.due ?? day(DateTime.now()),
        lead = item?.lead ?? 7,
        period = item?.period ?? RepeatPeriod.once;
    final result = await showDialog<Deadline>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(item == null ? '添加到期事项' : '修改到期事项'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (family) ...[
                DropdownButtonFormField<FamilyTask>(
                  initialValue: task,
                  decoration: const InputDecoration(labelText: '分工类别'),
                  items: [
                    for (final k in FamilyTask.values)
                      if (k == task || k.pet == (subject == Subject.pet))
                        DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                  onChanged: (v) => update(() {
                    task = v;
                    if (item == null) {
                      period =
                          v == FamilyTask.birthday ||
                              v == FamilyTask.anniversary
                          ? RepeatPeriod.yearly
                          : RepeatPeriod.once;
                    }
                  }),
                ),
                TextFormField(
                  initialValue: assignee,
                  maxLength: 40,
                  decoration: const InputDecoration(labelText: '负责人（选填）'),
                  onChanged: (v) => update(() => assignee = v),
                ),
              ],
              TextFormField(
                initialValue: action,
                maxLength: 100,
                decoration: const InputDecoration(labelText: '事项名称'),
                onChanged: (v) => update(() => action = v),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isoDay(due)),
                trailing: const Icon(LucideIcons.calendarDays),
                onTap: () async {
                  final d = await chooseDay(ctx, due);
                  if (d != null && ctx.mounted) update(() => due = d);
                },
              ),
              DropdownButtonFormField<int>(
                initialValue: lead,
                decoration: const InputDecoration(labelText: '提前提醒'),
                items: [
                  for (final n in ({
                    0,
                    1,
                    3,
                    7,
                    15,
                    30,
                    60,
                    90,
                    180,
                    lead,
                  }.toList()..sort()))
                    DropdownMenuItem(
                      value: n,
                      child: Text(n == 0 ? '当天' : '提前 $n 天'),
                    ),
                ],
                onChanged: (v) => update(() => lead = v!),
              ),
              DropdownButtonFormField<RepeatPeriod>(
                key: ValueKey(period),
                initialValue: period,
                decoration: const InputDecoration(labelText: '重复周期'),
                items: [
                  for (final p in RepeatPeriod.values)
                    DropdownMenuItem(value: p, child: Text(p.label)),
                ],
                onChanged: (v) => update(() => period = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed:
                  action.trim().isEmpty ||
                      action.trim().length > 100 ||
                      assignee.trim().length > 40 ||
                      assignee.trim().contains(RegExp(r'[\r\n]'))
                  ? null
                  : () => Navigator.pop(
                      ctx,
                      Deadline(
                        action.trim(),
                        due,
                        task: task,
                        assignee: assignee.trim(),
                        completed: item?.due == due && item?.period == period
                            ? item?.completed
                            : null,
                        snoozed: item?.due == due && item?.lead == lead
                            ? item?.snoozed
                            : null,
                        lead: lead,
                        period: period,
                        anchor: item?.due == due && item?.period == period
                            ? item?.anchor
                            : null,
                        lastFinished: item?.period == period
                            ? item?.lastFinished
                            : null,
                      ),
                    ),
              child: const Text('确认'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (item == null) {
        deadlines.add(result);
      } else if (item.action != result.action ||
          item.task != result.task ||
          item.assignee != result.assignee ||
          item.due != result.due ||
          item.period != result.period ||
          item.lead != result.lead) {
        deadlines[deadlines.indexOf(item)] = result;
      }
    });
  }

  Future<void> remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条记忆？'),
        content: Text(
          old!.fileName == null ? old!.title : '${old!.title}\n同时删除加密原件',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await submit(remove: true);
  }

  Widget field(
    String label,
    String value,
    ValueChanged<String> change,
    int limit, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      initialValue: value,
      onChanged: change,
      maxLength: limit,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 10,
      enabled: !busy,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.seed != null
            ? '导入预览'
            : widget.record == null
            ? '添加记忆'
            : '编辑记忆',
      ),
      actions: [
        PopupMenuButton<String>(
          tooltip: '导出文件',
          icon: const Icon(LucideIcons.download),
          enabled: !busy,
          onSelected: export,
          itemBuilder: (_) => [
            if (widget.record?.fileName != null && widget.files != null)
              const PopupMenuItem(value: 'original', child: Text('另存原件')),
            for (final ext in exportExtensions)
              PopupMenuItem(
                value: ext,
                child: Text('导出正文 · ${ext.toUpperCase()}'),
              ),
          ],
        ),
        if (widget.record != null)
          IconButton(
            icon: const Icon(LucideIcons.trash2),
            tooltip: '删除记忆',
            onPressed: busy ? null : remove,
          ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
            children: [
              if (busy) const LinearProgressIndicator(),
              if (receipt != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(receipt!.meta.fileName!),
                  subtitle: const Text('购买凭证 · 待保存'),
                  trailing: IconButton(
                    tooltip: '移除待保存凭证',
                    onPressed: busy
                        ? null
                        : () => setState(() => receipt = null),
                    icon: const Icon(LucideIcons.x),
                  ),
                )
              else if (widget.files != null &&
                  old?.digest == null &&
                  widget.seed == null &&
                  (subject == Subject.purchase || subject == Subject.parcel))
                TextButton.icon(
                  icon: const Icon(LucideIcons.paperclip),
                  label: const Text('添加购买凭证'),
                  onPressed: busy ? null : pickReceipt,
                ),
              if (old?.fileName != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.paperclip),
                  title: Text(old!.fileName!),
                ),
              DropdownButtonFormField<Subject>(
                initialValue: subject,
                decoration: const InputDecoration(labelText: '类别'),
                items: [
                  for (final s in Subject.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: busy
                    ? null
                    : (s) => setState(() {
                        if (s != subject) {
                          reminderOnly = false;
                          if (s!.protectedFile) allowed = false;
                        }
                        subject = s!;
                      }),
              ),
              field('标题', title, (s) => title = s, 200),
              field(
                subject.protectedFile ? '必要备注（避免填写完整号码）' : '内容',
                body,
                (s) => body = s,
                200000,
                lines: 4,
              ),
              if (subject == Subject.project)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(LucideIcons.listChecks),
                      label: const Text('拆分任务'),
                      onPressed: busy ? null : planProject,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(LucideIcons.chartNoAxesColumn),
                      label: const Text('进度报告'),
                      onPressed: busy ? null : reportProject,
                    ),
                  ],
                ),
              if (subject == Subject.customer)
                for (final line in customerSummary(
                  activities,
                  deadlines,
                  DateTime.now(),
                ))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(line),
                  ),
              if (subject == Subject.career)
                OutlinedButton.icon(
                  onPressed: busy ? null : matchJob,
                  icon: const Icon(LucideIcons.briefcaseBusiness),
                  label: const Text('职位匹配'),
                ),
              field('原因或背景', reason, (s) => reason = s, 2000, lines: 2),
              field(
                subject == Subject.web ? '来源网址' : '来源或链接',
                source,
                (s) => source = s,
                2048,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('记录日期 · ${isoDay(date)}'),
                trailing: const Icon(LucideIcons.calendarDays),
                onTap: busy
                    ? null
                    : () async {
                        final d = await chooseDay(context, date);
                        if (d != null && mounted) setState(() => date = d);
                      },
              ),
              if (activities.isNotEmpty || activitiesFor(subject).isNotEmpty)
                AbsorbPointer(
                  absorbing: busy,
                  child: ActivityEditor(
                    subject: subject,
                    rows: activities,
                    onChanged: (next) => setState(() {
                      activities
                        ..clear()
                        ..addAll(next);
                    }),
                  ),
                ),
              if ((subject == Subject.purchase || subject == Subject.parcel) &&
                  activities.any(
                    (a) =>
                        a.kind == ActivityKind.buy ||
                        a.kind == ActivityKind.delivered,
                  ))
                TextButton.icon(
                  icon: const Icon(LucideIcons.calendarPlus),
                  label: const Text('计算退换与保修期限'),
                  onPressed: busy
                      ? null
                      : () async {
                          final items = await reviewPurchaseTerms(
                            context,
                            activities,
                            deadlines,
                          );
                          if (mounted && items != null) {
                            setState(() => deadlines.addAll(items));
                          }
                        },
                ),
              for (final (i, d) in deadlines.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(d.label),
                  subtitle: Text(
                    [
                      '${isoDay(d.due)} · ${d.completed != null ? "已完成" : "提醒 ${isoDay(d.alert)}"}',
                      if (d.period != RepeatPeriod.once) d.period.label,
                      if (d.lastFinished != null)
                        '上次完成 ${isoDay(d.lastFinished!)}',
                    ].join(' · '),
                  ),
                  onTap: busy ? null : () => deadline(d),
                  leading: Checkbox(
                    value: d.completed != null,
                    onChanged: busy
                        ? null
                        : (v) => setState(
                            () => deadlines[i] = v!
                                ? d.finish(DateTime.now())
                                : d.reset(),
                          ),
                  ),
                  trailing: IconButton(
                    tooltip: '移除事项',
                    onPressed: busy
                        ? null
                        : () => setState(() => deadlines.removeAt(i)),
                    icon: const Icon(LucideIcons.x),
                  ),
                ),
              TextButton.icon(
                icon: const Icon(LucideIcons.calendarPlus),
                label: const Text('添加到期事项'),
                onPressed: busy ? null : () => deadline(),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('允许检索和引用'),
                subtitle: deadlines.isEmpty || reminderOnly
                    ? null
                    : Text(allowed && !archived ? '消息中心提醒已开启' : '资料提醒已隐藏'),
                value: allowed,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                        allowed = v;
                        reminderOnly = false;
                      }),
              ),
              if (!allowed && deadlines.isNotEmpty)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('仅提醒'),
                  subtitle: Text(archived ? '已归档，暂停提醒' : '消息中心仅显示类别和截止日期'),
                  value: reminderOnly,
                  onChanged: busy || archived
                      ? null
                      : (v) => setState(() => reminderOnly = v),
                ),
              if (widget.record != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('归档'),
                  subtitle: archived ? const Text('已从检索中移除') : null,
                  value: archived,
                  onChanged: busy ? null : (v) => setState(() => archived = v),
                ),
              if (widget.record != null)
                Text(
                  '创建于 ${old!.created.toString().substring(0, 16)}\n更新于 ${old!.updated.toString().substring(0, 16)}',
                ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton.icon(
                icon: const Icon(LucideIcons.check),
                label: const Text('保存记忆'),
                onPressed: busy ? null : submit,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
