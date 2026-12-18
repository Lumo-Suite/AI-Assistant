import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'build_feed.dart';
import 'inbox.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'office_calendar.dart';
import 'library_page.dart' show supportsLibrary;
import 'ledger.dart' show Book, passwordDialog;
import 'mail_sync.dart';
import 'vault.dart';
import 'workflows.dart';
import 'automation.dart';

class WorkflowPage extends StatefulWidget {
  const WorkflowPage({
    super.key,
    required this.agenda,
    this.records,
    this.accounts,
    this.builds,
  });
  final BuildFeed? builds;
  final Future<List<MailAccount>> Function()? accounts;
  final MemoryStore? records;
  final Agenda agenda;
  @override
  State<WorkflowPage> createState() => _WorkflowPageState();
}

class _WorkflowPageState extends State<WorkflowPage> {
  bool busy = false;
  List<String> problems = [];
  @override
  void initState() {
    super.initState();
    reloadFailures();
  }

  Future<void> reloadFailures() async {
    try {
      final recent = await failures(widget.agenda);
      if (mounted) setState(() => problems = recent);
    } catch (_) {
      if (mounted) setState(() => error = '无法读取失败记录');
    }
  }

  bool previewing = false;
  String? error;
  final prompt = TextEditingController();
  Workflows get state => Workflows.load(widget.agenda);
  @override
  void dispose() {
    prompt.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = '操作失败，未保存修改，请重试';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          previewing = false;
        });
      }
    }
  }

  Future<void> save(Workflows next) =>
      widget.agenda.replace(widget.agenda.entries, automation: next.toJson());
  Future<void> edit([Rule? old]) async {
    Rule initial;
    try {
      initial =
          old ??
          (prompt.text.trim().isEmpty
              ? const Rule(Trigger.large)
              : Rule.suggest(prompt.text));
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    Trigger trigger = initial.trigger;
    bool automatic = initial.automatic;
    bool records = initial.records;
    bool calendar = initial.calendar;
    bool remoteBuilds = initial.remoteBuilds;
    String title = initial.title, threshold = yuan(initial.threshold);
    String? warning;
    final next = await showModalBottomSheet<Rule>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              18,
              0,
              18,
              MediaQuery.viewInsetsOf(ctx).bottom + 18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('规则预览', style: Theme.of(ctx).textTheme.titleLarge),
                DropdownButtonFormField<Trigger>(
                  initialValue: trigger,
                  decoration: const InputDecoration(labelText: '触发条件'),
                  items: [
                    for (final t in Trigger.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: old != null
                      ? null
                      : (v) => refresh(() {
                          trigger = v!;
                          records = false;
                          calendar = false;
                          remoteBuilds = false;
                        }),
                ),
                if (trigger == Trigger.large)
                  TextFormField(
                    initialValue: threshold,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: '近 30 天单笔支出至少（元）',
                    ),
                    onChanged: (v) => threshold = v,
                  ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: title,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: '添加本机待办',
                    hintText: trigger.title,
                  ),
                  onChanged: (v) => title = v,
                ),
                if (trigger == Trigger.build && widget.builds != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('关联配对电脑的构建结果'),
                    value: remoteBuilds,
                    onChanged: (v) => refresh(() => remoteBuilds = v),
                  ),
                if (trigger.supportsCalendar && officeSupported)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('关联简报日历'),
                    value: calendar,
                    onChanged: (v) => refresh(() => calendar = v),
                  ),
                if (trigger.supportsRecords &&
                    (supportsLibrary || widget.records != null))
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('关联档案提醒'),
                    value: records,
                    onChanged: (v) => refresh(() => records = v),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动添加本机待办'),
                  value: automatic,
                  onChanged: (v) => refresh(() => automatic = v),
                ),
                if (warning != null) Text(warning!),
                FilledButton.icon(
                  icon: const Icon(LucideIcons.check),
                  label: const Text('保存规则'),
                  onPressed: () {
                    try {
                      if (old == null && state.rules.containsKey(trigger)) {
                        throw const FormatException('已有同类规则，请直接编辑');
                      }
                      Navigator.pop(
                        ctx,
                        Rule(
                          trigger,
                          records: trigger.supportsRecords && records,
                          calendar: trigger.supportsCalendar && calendar,
                          remoteBuilds:
                              trigger == Trigger.build && remoteBuilds,
                          active: initial.active,
                          automatic: automatic,
                          title: title.trim(),
                          threshold: trigger == Trigger.large
                              ? parseCents(threshold)
                              : 100000,
                        ),
                      );
                    } on FormatException catch (e) {
                      refresh(() => warning = e.message);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || next == null) return;
    await run(() => save(state.put(next)));
    if (mounted && error == null) prompt.clear();
  }

  Future<void> preview() async {
    final initialRules = widget.agenda.workflows;
    final initialEntries = widget.agenda.entries;
    final raw = await widget.agenda.preferences.getString('personal.ledger.v1');
    if (!mounted) return;
    Book? book;
    if (raw != null && raw.startsWith(Vault.prefix)) {
      setState(() => previewing = true);
      final password = await passwordDialog(context, '临时解锁财务与邮件预览');
      if (!mounted || password == null) return;
      setState(() => previewing = false);
      try {
        book = (await Vault.open(raw, password)).$2;
      } catch (_) {
        throw const FormatException('密码错误或账本无法读取');
      }
    } else if (raw != null) {
      book = Book.decode(raw);
    }
    var failed = false;
    Future<Map<int, Inbox>> readBoxes() async {
      final boxes = <int, Inbox>{};
      if (!supportsMailSync && widget.accounts == null) return boxes;
      try {
        for (final a in await (widget.accounts ?? mailAccounts)()) {
          if (a.progress == null) {
            failed = true;
            continue;
          }
          if (!a.progress!.paused) boxes[a.id] = a.progress!.inbox;
        }
      } catch (_) {
        failed = true;
      }
      return boxes;
    }

    final boxes = await readBoxes();
    if (!mounted) return;
    final rules = state;
    final store = widget.records ?? DeviceMemoryStore();
    final records = rules.needsRecords()
        ? await store.read()
        : const <Memory>[];
    var meetings = const <OfficeEvent>[];
    String? calendarIssue;
    if (rules.needsCalendar()) {
      try {
        meetings = await calendarForRules(widget.agenda);
        if (meetings.isEmpty) calendarIssue = '简报日历未选择或今日无会议';
      } catch (_) {
        calendarIssue = '简报日历不可用，请检查权限与选择';
      }
    }
    if (!mounted) return;
    final matches = rules.preview(
      DateTime.now(),
      book,
      boxes,
      widget.agenda.entries,
      records: records,
      meetings: meetings,
      builds: widget.builds,
    );
    final picks = matches.take(50).toSet();
    setState(() => previewing = true);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .72,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '执行预览 · ${matches.length} 项',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  if (failed) const Text('部分邮件数据读取失败'),
                  if (calendarIssue != null) Text(calendarIssue),
                  if (rules.rules[Trigger.build]?.remoteBuilds == true &&
                      widget.builds?.active(DateTime.now()).isEmpty == true)
                    const Text('暂无配对电脑的未解决构建失败'),
                  if (!boxes.values.any((b) => b.enabled))
                    const Text('暂无启用的统一收件箱'),
                  Expanded(
                    child: matches.isEmpty
                        ? const Center(child: Text('没有新增待办'))
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, i) {
                              final r = matches[i];
                              return CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: picks.contains(r),
                                title: Text(r.entry.title),
                                subtitle: Text(
                                  '${r.trigger.label} · ${isoDay(r.entry.date)}\n${r.detail}',
                                ),
                                onChanged: (v) => refresh(() {
                                  if (v == true) {
                                    picks.add(r);
                                  } else {
                                    picks.remove(r);
                                  }
                                }),
                              );
                            },
                          ),
                  ),
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.listChecks),
                    onPressed: picks.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, true),
                    label: Text('添加 ${picks.length} 项待办'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(() => previewing = false);
    if (ok == true && mounted) {
      final fresh = rules.needsRecords()
          ? await store.read()
          : const <Memory>[];
      final current = meetings.isEmpty
          ? meetings
          : await calendarForRules(widget.agenda);
      final latestBoxes = boxes.isEmpty ? boxes : await readBoxes();
      final latestRaw = await widget.agenda.preferences.getString(
        'personal.ledger.v1',
      );
      if (!mounted) return;
      if (initialRules != widget.agenda.workflows ||
          initialEntries != widget.agenda.entries ||
          widget.agenda.writing) {
        throw const FormatException('日程或规则已变化，请重新预览');
      }
      if (latestRaw != raw) throw const FormatException('账本已变化，请重新预览');
      final ids = rules
          .preview(
            DateTime.now(),
            book,
            latestBoxes,
            widget.agenda.entries,
            records: fresh,
            meetings: current,
            builds: widget.builds,
          )
          .map((r) => (r.entry.id, r.entry.title, r.entry.date, r.detail))
          .toSet();
      if (picks.any(
        (r) =>
            !ids.contains((r.entry.id, r.entry.title, r.entry.date, r.detail)),
      )) {
        throw FormatException(
          picks.any((r) => r.trigger == Trigger.build) &&
                  rules.rules[Trigger.build]?.remoteBuilds == true
              ? '构建或提醒已变化，请重新预览'
              : boxes.isNotEmpty
              ? '邮件或提醒已变化，请重新预览'
              : meetings.isNotEmpty
              ? '会议或提醒已变化，请重新预览'
              : rules.needsRecords()
              ? '档案提醒已变化，请重新预览'
              : '提醒已变化，请重新预览',
        );
      }
      await rules.execute(widget.agenda, picks.toList());
    }
  }

  @override
  Widget build(BuildContext context) {
    final workflows = state;
    return Scaffold(
      appBar: AppBar(
        title: const Text('自动化规则'),
        actions: [
          IconButton(
            tooltip: '执行预览',
            onPressed: busy ? null : () => run(preview),
            icon: const Icon(LucideIcons.play),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              children: [
                if (busy && !previewing) const LinearProgressIndicator(),
                TextField(
                  controller: prompt,
                  textInputAction: TextInputAction.done,
                  onSubmitted: busy ? null : (_) => edit(),
                  decoration: InputDecoration(
                    hintText: '消费满 500 元提醒我',
                    suffixIcon: IconButton(
                      tooltip: '新建规则',
                      onPressed: busy ? null : () => edit(),
                      icon: const Icon(LucideIcons.plus),
                    ),
                  ),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                for (final rule in workflows.rules.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${rule.trigger.label} · ${rule.automatic ? "自动" : "手动"}',
                    ),
                    subtitle: Text(
                      '${rule.task}${rule.trigger == Trigger.large ? " · ≥ ¥${yuan(rule.threshold)}" : ""}${rule.records ? " · 已关联档案" : ""}${rule.calendar ? " · 已关联日历" : ""}${rule.remoteBuilds ? " · 已关联电脑" : ""}',
                    ),
                    leading: Switch(
                      value: rule.active,
                      onChanged: busy
                          ? null
                          : (v) =>
                                run(() => save(workflows.put(rule.enabled(v)))),
                    ),
                    onTap: busy ? null : () => edit(rule),
                    trailing: IconButton(
                      tooltip: '移除规则',
                      icon: const Icon(LucideIcons.trash2),
                      onPressed: busy
                          ? null
                          : () =>
                                run(() => save(workflows.remove(rule.trigger))),
                    ),
                  ),
                if (workflows.rules.isNotEmpty)
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(preview),
                    icon: const Icon(LucideIcons.play),
                    label: const Text('预览并执行'),
                  ),
                const Divider(height: 28),
                if (problems.isNotEmpty)
                  ExpansionTile(
                    title: Text('自动执行失败记录 · ${problems.length}'),
                    children: [
                      TextButton.icon(
                        icon: const Icon(LucideIcons.refreshCw),
                        label: const Text('重试自动规则'),
                        onPressed: busy
                            ? null
                            : () => run(() async {
                                final count = await autoRun(
                                  widget.agenda,
                                  ready: () => mounted,
                                  records: widget.records,
                                  accounts: widget.accounts,
                                  builds: widget.builds,
                                );
                                await reloadFailures();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        count < 0 ? '重试失败' : '新增 $count 项待办',
                                      ),
                                    ),
                                  );
                                }
                              }),
                      ),
                      for (final problem in problems)
                        ListTile(title: Text(problem)),
                    ],
                  ),
                Text(
                  '执行记录 · ${workflows.runs.length}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final r in workflows.runs)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(r.entry.title),
                    subtitle: Text(
                      '${r.executed.toString().substring(0, 16)} · ${r.undone ? "已撤销" : r.trigger.label}',
                    ),
                    trailing: r.undone
                        ? null
                        : IconButton(
                            icon: const Icon(LucideIcons.undo2),
                            tooltip: '撤销待办',
                            onPressed: busy
                                ? null
                                : () => run(
                                    () => workflows.undo(widget.agenda, r),
                                  ),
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
