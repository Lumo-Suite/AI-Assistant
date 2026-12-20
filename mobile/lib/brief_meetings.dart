import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'brief_calendar.dart';
import 'meeting.dart';
import 'office_calendar.dart';

class BriefMeetings extends StatefulWidget {
  const BriefMeetings({super.key, required this.agenda, required this.save});
  final Agenda agenda;
  final Future<bool> Function(List<Entry>) save;
  @override
  State<BriefMeetings> createState() => BriefMeetingsState();
}

class BriefMeetingsState extends State<BriefMeetings> {
  late final prefs = widget.agenda.preferences;
  late final visibility = MeetingVisibility(prefs);
  List<String> keys = [];
  List<OfficeEvent> events = [];
  bool editing = false;
  int revision = 0;
  String? error;
  DateTime lastRead = DateTime.now();

  @override
  void initState() {
    super.initState();
    load();
  }

  void clear() {
    revision++;
    setState(() => events = []);
  }

  bool get hidden => [
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ].contains(WidgetsBinding.instance.lifecycleState);

  void tick() {
    if (hidden || editing || keys.isEmpty) return;
    if (DateTime.now().difference(lastRead).inMinutes.abs() >= 5) {
      load();
    } else {
      setState(() {});
    }
  }

  Future<void> load() async {
    if (hidden || editing) return;
    final token = ++revision;
    final now = DateTime.now();
    try {
      final ids = await prefs.getStringList(briefCalendarKey) ?? [];
      if (!mounted || token != revision) return;
      keys = ids;
      if (ids.isNotEmpty) await visibility.read(now);
      if (!mounted || token != revision) return;
      final rows = await briefEvents(ids, now);
      if (!mounted || token != revision) return;
      setState(() {
        lastRead = now;
        events = rows;
        error = null;
      });
    } catch (e) {
      if (mounted && token == revision) {
        setState(() {
          events = [];
          error = e is FormatException ? '日历不可用，请检查权限或重新选择' : '日历读取失败';
        });
      }
    }
  }

  Future<void> configure() async {
    if (editing) return;
    final token = ++revision;
    setState(() => editing = true);
    try {
      final choices = await readCalendars(request: true);
      if (!mounted || token != revision) return;
      final selected = choices.map(sourceKey).where(keys.contains).toSet();
      final next = await showDialog<List<String>>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            scrollable: true,
            title: const Text('简报日历'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (choices.isEmpty) const Text('没有可读取的日历'),
                for (final s in choices)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.name),
                    subtitle: Text(s.account),
                    value: selected.contains(sourceKey(s)),
                    onChanged: (v) => refresh(() {
                      if (v == true) {
                        selected.add(sourceKey(s));
                      } else {
                        selected.remove(sourceKey(s));
                      }
                    }),
                  ),
                if (selected.length > 100) const Text('最多选择 100 个日历'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: selected.length > 100
                    ? null
                    : () => Navigator.pop(ctx, selected.toList()),
                child: Text(selected.isEmpty ? '停用' : '保存'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || token != revision || next == null) return;
      await prefs.setStringList(briefCalendarKey, next);
      if (mounted) setState(() => events = []);
    } catch (_) {
      if (mounted) {
        setState(() {
          events = [];
          error = '无法设置日历，请检查权限';
        });
      }
      return;
    } finally {
      if (mounted) setState(() => editing = false);
    }
    if (mounted) await load();
  }

  Future<void> change(
    OfficeEvent? event, {
    bool ignore = false,
    bool disable = false,
  }) async {
    if (editing) return;
    revision++;
    setState(() => editing = true);
    try {
      if (disable) await prefs.remove(briefCalendarKey);
      await visibility.update(event, DateTime.now(), ignore: ignore);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('简报设置保存失败')));
      }
    } finally {
      if (mounted) setState(() => editing = false);
    }
    if (mounted) await load();
  }

  Future<void> open(OfficeEvent e, String action) async {
    if (editing || !events.contains(e) || hidden) return;
    final now = DateTime.now();
    if (action == 'later' || action == 'ignore') {
      await change(e, ignore: action == 'ignore');
      return;
    }
    final note = [
      isoDay(now),
      e.period(now),
      e.title,
      if (e.location.isNotEmpty) e.location,
    ].join(' · ');
    if (action == 'ask') {
      final conflict = events.any(e.overlaps);
      Navigator.pop(
        context,
        [
          '请根据以下会议信息整理议程和会前材料清单。',
          if (conflict) '时间有冲突，请提出协调建议。',
          note,
        ].join('\n'),
      );
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => MeetingPage(
          agenda: widget.agenda,
          save: widget.save,
          initialNote: note,
          initialDate: now,
        ),
      ),
    );
    if (mounted) await load();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final pending = events.where((e) => e.end.isAfter(now)).toList();
    final shown = pending.where((e) => !visibility.hidden(e, now)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(LucideIcons.calendarDays),
          title: Text(keys.isEmpty ? '今日会议' : '今日会议 · ${shown.length}'),
          subtitle: error != null
              ? Text(error!)
              : keys.isEmpty
              ? const Text('未选择日历')
              : null,
          onTap: editing ? null : configure,
          trailing: keys.isEmpty
              ? const Icon(LucideIcons.plus)
              : IconButton(
                  tooltip: '停用简报日历',
                  icon: const Icon(LucideIcons.unlink),
                  onPressed: editing ? null : () => change(null, disable: true),
                ),
        ),
        if (shown.length < pending.length)
          TextButton.icon(
            icon: const Icon(LucideIcons.eye),
            label: Text('恢复显示 ${pending.length - shown.length} 项'),
            onPressed: editing ? null : () => change(null),
          ),
        for (final e in shown)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              events.any(e.overlaps)
                  ? LucideIcons.triangleAlert
                  : LucideIcons.clock,
              color: events.any(e.overlaps)
                  ? Theme.of(context).colorScheme.error
                  : null,
            ),
            title: Text(e.title),
            subtitle: Text(
              [
                e.period(now),
                if (events.any(e.overlaps)) '时间冲突',
                if (!e.busy) '空闲',
                if (e.location.isNotEmpty) e.location,
                e.source.name,
              ].join(' · '),
            ),
            onTap: editing ? null : () => open(e, 'notes'),
            trailing: PopupMenuButton<String>(
              tooltip: '会议操作',
              enabled: !editing,
              onSelected: (action) => open(e, action),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'notes', child: Text('打开会议纪要')),
                PopupMenuItem(value: 'ask', child: Text('交给电脑助理准备材料')),
                PopupMenuItem(value: 'later', child: Text('15 分钟后再显示')),
                PopupMenuItem(value: 'ignore', child: Text('今天忽略')),
              ],
            ),
          ),
      ],
    );
  }
}
