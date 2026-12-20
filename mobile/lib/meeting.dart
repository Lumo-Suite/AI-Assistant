import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'dictation.dart';
import 'planner.dart';
import 'office_calendar.dart';
import 'office_calendar_page.dart';
import 'personal_storage.dart' show meetingDraftKey, PersonalStorage;

enum Period {
  daily('日报'),
  weekly('周报'),
  monthly('月报');

  const Period(this.label);
  final String label;
}

String workReport(List<Entry> entries, Period period, DateTime anchor) {
  final from = switch (period) {
    Period.daily => day(anchor),
    Period.weekly => day(anchor, 1 - anchor.weekday),
    Period.monthly => DateTime(anchor.year, anchor.month),
  };
  final until = switch (period) {
    Period.daily => day(from, 1),
    Period.weekly => day(from, 7),
    Period.monthly => DateTime(from.year, from.month + 1),
  };
  final rows =
      entries
          .where((e) => !e.date.isBefore(from) && e.date.isBefore(until))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
  final done = rows.where((e) => e.done).length;
  return [
    '${period.label} · ${isoDay(from)} 至 ${isoDay(day(until, -1))}',
    '计划 ${rows.length} 项 · 已完成 $done 项 · 待办 ${rows.length - done} 项',
    for (final e in rows)
      '${e.done ? "[完成]" : "[待办]"} ${isoDay(e.date)} ${e.title}',
  ].join('\n');
}

class Minutes {
  Minutes(String text, DateTime anchor, Iterable<Entry> existing) {
    final seen = existing.map((e) => (day(e.date), e.title)).toSet();
    for (final original in const LineSplitter().convert(text)) {
      final line = original.trim().replaceFirst(
        RegExp(r'^(?:[-*•]|\d+[.)、])\s*'),
        '',
      );
      if (line.isEmpty) continue;
      if (RegExp(
        r'^(?:决定|决议|结论|确认|决定事项|decision)\s*[:：]',
        caseSensitive: false,
      ).hasMatch(line)) {
        decisions.add(line);
        continue;
      }
      final marker = RegExp(
        r'^(?:待办|行动项|任务|跟进|TODO|Action item)\s*[:：]\s*',
        caseSensitive: false,
      );
      if (!marker.hasMatch(line) && !line.contains('负责')) continue;
      var content = line.replaceFirst(marker, '').trim();
      final dates = RegExp(
        r'(?<!\d)(\d{4})[-年/](\d{1,2})[-月/](\d{1,2})(?!\d)日?',
      ).allMatches(content);
      final offsets = RegExp('今天|明天|后天|下周[一二三四五六日天]').allMatches(content);
      if (dates.length + offsets.length > 1) {
        warnings.add(line);
        continue;
      }
      final explicit = dates.firstOrNull, relative = offsets.firstOrNull;
      DateTime? date;
      if (explicit != null) {
        final year = int.parse(explicit[1]!),
            month = int.parse(explicit[2]!),
            d = int.parse(explicit[3]!);
        date = DateTime(year, month, d);
        if (year < 2000 ||
            year > 2200 ||
            date.year != year ||
            date.month != month ||
            date.day != d) {
          warnings.add(line);
          continue;
        }
      } else if (relative != null) {
        date = recognize(relative[0]!, anchor);
      }
      final token = explicit?[0] ?? relative?[0];
      if (token != null) {
        content = content
            .replaceFirst(
              RegExp('(?:截止(?:于)?[：:]?\\s*)?${RegExp.escape(token)}前?'),
              '',
            )
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
      }
      if (content.isEmpty) {
        warnings.add(line);
        continue;
      }
      final due = date ?? day(anchor);
      if (!seen.add((due, content))) continue;
      final entry = Entry(content, due);
      tasks.add(entry);
      if (date == null) undated.add(entry.id);
    }
  }
  final decisions = <String>{},
      warnings = <String>[],
      tasks = <Entry>[],
      undated = <String>{};
}

class MeetingPage extends StatefulWidget {
  const MeetingPage({
    super.key,
    required this.agenda,
    required this.save,
    this.initialNote,
  });
  final String? initialNote;
  final Agenda agenda;
  final Future<bool> Function(List<Entry>) save;
  @override
  State<MeetingPage> createState() => _MeetingPageState();
}

class _MeetingPageState extends State<MeetingPage> {
  bool draftReady = false;
  bool get encrypted => widget.agenda.preferences is PersonalStorage;
  late final AppLifecycleListener lifecycle;
  Timer? debounce;
  Future<void> writes = Future.value();
  int revision = 0, saved = 0;
  bool leaving = false, saveFailed = false;
  bool get dirty => revision != saved;
  final text = TextEditingController();
  DateTime date = day(DateTime.now());
  DateTime? reportDate;
  Period period = Period.weekly;
  bool report = false, busy = false;
  Minutes? result;
  final selected = <String>{};
  String? status;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onInactive: flush);
    restore();
  }

  Future<void> restore() async {
    setState(() {
      busy = true;
      status = null;
    });
    try {
      final raw = await widget.agenda.preferences.getString(meetingDraftKey);
      if (!mounted) return;
      final data = raw == null ? null : jsonDecode(raw);
      setState(() {
        if (data != null) {
          text.text = data['text'];
          date = DateTime.parse(data['date']);
        }
        draftReady = true;
      });
    } catch (_) {
      if (mounted) setState(() => status = '草稿读取失败');
    } finally {
      if (mounted) setState(() => busy = false);
      if (mounted && draftReady && widget.initialNote != null) {
        appendNote(widget.initialNote!);
        if (date != day(DateTime.now())) {
          setState(() => status = '沿用原草稿日期，请核对行动项日期');
        }
      }
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    debounce?.cancel();
    text.dispose();
    super.dispose();
  }

  void edited() {
    result = null;
    selected.clear();
    status = null;
    revision++;
    debounce?.cancel();
    if (encrypted && text.text.isNotEmpty) {
      debounce = Timer(const Duration(milliseconds: 700), flush);
    }
  }

  Future<void> flush() async {
    if (encrypted && dirty && !busy && !leaving && text.text.isNotEmpty) {
      await draft(false, automatic: true);
    }
  }

  Future<bool> prepare() async {
    if (busy || leaving) return false;
    if (encrypted && dirty && text.text.isNotEmpty) {
      await draft(false);
    }
    return mounted && !leaving && ModalRoute.of(context)?.isCurrent == true;
  }

  Future<void> draft(bool clear, {bool automatic = false}) async {
    debounce?.cancel();
    final version = revision;
    final store = widget.agenda.preferences;
    final raw = jsonEncode({'date': isoDay(date), 'text': text.text});
    if (!automatic) setState(() => busy = true);
    // Queue clears behind pending writes so a slow save cannot revive a draft.
    writes = writes.then((_) async {
      try {
        if (clear) {
          await store.remove(meetingDraftKey);
        } else if (saved != version) {
          await store.setString(meetingDraftKey, raw);
        }
        saved = version;
        if (!mounted) return;
        setState(() {
          saveFailed = false;
          if (clear) {
            text.clear();
            result = null;
            selected.clear();
            status = '草稿已清除';
          } else if (!automatic) {
            status = '已保存本机草稿';
          }
        });
      } catch (_) {
        if (mounted) setState(() => saveFailed = true);
      }
    });
    await writes;
    if (mounted && !automatic) setState(() => busy = false);
  }

  Future<void> leave() async {
    if (busy || leaving) return;
    setState(() => leaving = true);
    if (encrypted && dirty && text.text.isNotEmpty) {
      await draft(false, automatic: true);
    } else {
      await writes;
    }
    if (!mounted) return;
    if (dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('放弃未保存的修改？'),
          content: Text(saveFailed ? '保存失败，离开后本次修改会丢失。' : '离开后仅保留上次保存的草稿。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('继续编辑'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('放弃修改'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (discard != true) {
        setState(() => leaving = false);
        return;
      }
    }
    Navigator.pop(context);
  }

  void parse() {
    setState(() {
      final m = Minutes(text.text, date, widget.agenda.entries);
      result = m;
      selected
        ..clear()
        ..addAll(
          m.tasks.where((e) => !m.undated.contains(e.id)).map((e) => e.id),
        );
      status = null;
    });
  }

  Future<void> dictate() async {
    if (!await prepare() || !mounted) return;
    final addition = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dictation(speech: DeviceSpeech()),
    );
    if (!mounted || addition == null) return;
    appendNote(addition, allowRepeat: true);
  }

  Future<void> calendar() async {
    if (!await prepare() || !mounted) return;
    final note = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => OfficeCalendarPage(initial: date)),
    );
    if (!mounted || note == null) return;
    appendNote(note);
  }

  void appendNote(String note, {bool allowRepeat = false}) {
    if (!allowRepeat && text.text.split('\n').contains(note)) return;
    final next = [if (text.text.isNotEmpty) text.text, note].join('\n');
    if (next.length > 50000) {
      setState(() => status = '会议草稿超过 50000 字');
      return;
    }
    setState(() {
      text.text = next;
      edited();
    });
  }

  Future<void> commit() async {
    if (!await prepare()) return;
    final existing = widget.agenda.entries;
    final seen = existing.map((e) => (day(e.date), e.title)).toSet();
    final extra = result!.tasks
        .where(
          (e) => selected.contains(e.id) && seen.add((day(e.date), e.title)),
        )
        .toList();
    setState(() => busy = true);
    var ok = extra.isEmpty;
    try {
      if (!ok) ok = await widget.save([...extra, ...existing]);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      if (ok) {
        result = null;
        selected.clear();
      }
      status = ok ? '已添加 ${extra.length} 项待办' : '日程保存失败，请重试';
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty && !busy && !leaving,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(leave());
    },
    child: AbsorbPointer(absorbing: leaving, child: page(context)),
  );

  Widget page(BuildContext context) {
    final m = result;
    final anchor = report ? reportDate ?? date : date;
    final summary = workReport(widget.agenda.entries, period, anchor);
    final copy = report
        ? summary
        : [
            if (m != null) ...m.decisions,
            if (m != null)
              for (final t in m.tasks)
                if (selected.contains(t.id)) '${isoDay(t.date)} ${t.title}',
          ].join('\n');
    return Scaffold(
      appBar: AppBar(
        title: const Text('会议与报告'),
        actions: [
          if (!report)
            IconButton(
              icon: const Icon(LucideIcons.mic),
              tooltip: '语音转写',
              onPressed: busy || !draftReady ? null : dictate,
            ),
          if (copy.isNotEmpty)
            IconButton(
              icon: const Icon(LucideIcons.copy),
              tooltip: '复制文本',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: copy));
                if (mounted) setState(() => status = '已复制');
              },
            ),
        ],
      ),
      bottomNavigationBar: !report && m != null && m.tasks.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: FilledButton.icon(
                  onPressed: busy || selected.isEmpty ? null : commit,
                  icon: const Icon(LucideIcons.calendarPlus),
                  label: Text('加入日程 · ${selected.length} 项'),
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('会议纪要')),
                    ButtonSegment(value: true, label: Text('工作报告')),
                  ],
                  selected: {report},
                  showSelectedIcon: false,
                  onSelectionChanged: busy
                      ? null
                      : (s) => setState(() {
                          report = s.single;
                          status = null;
                        }),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      icon: const Icon(LucideIcons.calendarDays),
                      label: Text(isoDay(anchor)),
                      onPressed: busy
                          ? null
                          : () async {
                              final d = await chooseDay(context, anchor);
                              if (d != null && mounted) {
                                setState(() {
                                  if (report) {
                                    reportDate = d;
                                  } else if (date != d) {
                                    date = d;
                                    if (text.text.isNotEmpty) edited();
                                  }
                                });
                              }
                            },
                    ),
                    if (officeSupported && !report)
                      IconButton(
                        icon: const Icon(LucideIcons.calendarSearch),
                        tooltip: '会议日历',
                        onPressed: busy || !draftReady ? null : calendar,
                      ),
                    if (officeSupported && copy.isNotEmpty)
                      IconButton(
                        icon: const Icon(LucideIcons.share2),
                        tooltip: report ? '分享工作报告' : '分享会议纪要',
                        onPressed: busy
                            ? null
                            : () async {
                                if (await prepare() && context.mounted) {
                                  await shareOffice(context, copy);
                                }
                              },
                      ),
                  ],
                ),
                if (busy) const LinearProgressIndicator(),
                if (!busy && !draftReady)
                  TextButton.icon(
                    onPressed: restore,
                    icon: const Icon(LucideIcons.refreshCw),
                    label: const Text('重新读取草稿'),
                  ),
                if (status != null) Text(status!),
                if (saveFailed)
                  Text(
                    '草稿保存失败，请重试',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (report) ...[
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final p in Period.values)
                        ChoiceChip(
                          label: Text(p.label),
                          selected: period == p,
                          onSelected: (_) => setState(() => period = p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SelectableText(summary),
                ] else ...[
                  TextField(
                    controller: text,
                    minLines: 4,
                    maxLines: 10,
                    enabled: !busy && !leaving && draftReady,
                    maxLength: 50000,
                    decoration: const InputDecoration(
                      labelText: '会议笔记或转写文字',
                      hintText: '决定：周五上线\n待办：小李明天提交测试报告',
                    ),
                    onChanged: (_) => setState(edited),
                  ),
                  if (draftReady && !saveFailed && text.text.isNotEmpty)
                    Text(
                      dirty
                          ? '修改尚未保存'
                          : encrypted
                          ? '已加密保存到本机'
                          : '已保存到本机',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Row(
                    children: [
                      IconButton(
                        tooltip: '保存本机草稿',
                        icon: const Icon(LucideIcons.save),
                        onPressed: busy || !draftReady || text.text.isEmpty
                            ? null
                            : () => draft(false),
                      ),
                      IconButton(
                        tooltip: '清除草稿',
                        icon: const Icon(LucideIcons.trash2),
                        onPressed: busy || !draftReady
                            ? null
                            : () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('清除会议草稿？'),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: const Text('取消'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        child: const Text('确认清除'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true && mounted) await draft(true);
                              },
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        icon: const Icon(LucideIcons.listChecks),
                        onPressed: busy || text.text.trim().isEmpty
                            ? null
                            : parse,
                        label: const Text('提取纪要'),
                      ),
                    ],
                  ),
                  if (m != null) ...[
                    for (final d in m.decisions) SelectableText(d),
                    for (final w in m.warnings)
                      Text(
                        '请核对日期和内容 · $w',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (m.tasks.isEmpty) const Text('暂无新增行动项'),
                    for (final (i, t) in m.tasks.indexed)
                      CheckboxListTile(
                        value: selected.contains(t.id),
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                if (v == true) {
                                  selected.add(t.id);
                                } else {
                                  selected.remove(t.id);
                                }
                              }),
                        contentPadding: EdgeInsets.zero,
                        title: Text(t.title),
                        subtitle: Text(
                          '${isoDay(t.date)}${m.undated.contains(t.id) ? " · 截止日待确认" : ""}',
                        ),
                        secondary: IconButton(
                          icon: const Icon(LucideIcons.calendarDays),
                          tooltip: '调整截止日',
                          onPressed: busy
                              ? null
                              : () async {
                                  final d = await chooseDay(context, t.date);
                                  if (d != null && mounted) {
                                    setState(() {
                                      m.tasks[i] = t.reschedule(d);
                                      m.undated.remove(t.id);
                                      selected.add(t.id);
                                    });
                                  }
                                },
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
