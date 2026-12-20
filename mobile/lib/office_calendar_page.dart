import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'cloud_calendar.dart';
import 'office_calendar.dart';
import 'office_robot_page.dart';
import 'planner.dart';

Future<void> shareOffice(BuildContext context, String text) async {
  final destination = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('分享预览'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextButton.icon(
            icon: const Icon(LucideIcons.bot),
            label: const Text('群机器人 · Slack · Teams'),
            onPressed: () => Navigator.pop(ctx, 'robot'),
          ),
          SelectableText(text),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        if (defaultTargetPlatform == TargetPlatform.android)
          for (final app in const {
            'feishu': '飞书',
            'ding': '钉钉',
            'wecom': '企业微信',
          }.entries)
            TextButton.icon(
              icon: const Icon(LucideIcons.send),
              label: Text(app.value),
              onPressed: () => Navigator.pop(ctx, app.key),
            ),
        FilledButton.icon(
          icon: const Icon(LucideIcons.share2),
          label: const Text('系统分享'),
          onPressed: () => Navigator.pop(ctx, 'system'),
        ),
      ],
    ),
  );
  if (destination == null || !context.mounted) return;
  if (destination == 'robot') {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => OfficeRobotPage(text: text)),
    );
    return;
  }
  try {
    await officeChannel.invokeMethod<void>('share', {
      'text': text,
      'app': destination,
    });
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is PlatformException ? e.message ?? '分享失败' : '分享不可用'),
        ),
      );
    }
  }
}

typedef CalendarNote = ({DateTime date, String text});

class OfficeCalendarPage extends StatefulWidget {
  const OfficeCalendarPage({
    super.key,
    required this.initial,
    this.connect = connectCalendar,
  });
  final Future<CloudCalendar> Function(CalendarProvider) connect;
  final DateTime initial;
  @override
  State<OfficeCalendarPage> createState() => _OfficeCalendarPageState();
}

class _OfficeCalendarPageState extends State<OfficeCalendarPage> {
  late DateTime date = widget.initial;
  List<CalendarSource>? sources;
  List<OfficeEvent>? events;
  final selected = <String>{};
  bool busy = false;
  bool authorizing = false;
  CalendarProvider? provider;
  CloudCalendar? cloud;
  int revision = 0;
  String? error;
  late final AppLifecycleListener life;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(
      onPause: () {
        if (!authorizing) clear();
      },
      onResume: () {
        if (!busy && provider == null) load();
      },
    );
    load();
  }

  void clear() {
    revision++;
    cloud?.close();
    cloud = null;
    setState(() {
      error = null;
      authorizing = false;
      busy = false;
      sources = null;
      events = null;
      selected.clear();
    });
  }

  @override
  void dispose() {
    cloud?.close();
    life.dispose();
    super.dispose();
  }

  Future<void> load({bool request = false, bool read = false}) async {
    final remote = provider;
    if (remote != null && cloud == null && !request) return;
    final token = ++revision;
    setState(() {
      busy = true;
      events = null;
      error = null;
    });
    try {
      if (remote != null && cloud == null) {
        authorizing = true;
        final session = await widget.connect(remote);
        if (!mounted || token != revision) {
          session.close();
          return;
        }
        authorizing = false;
        cloud = session;
      }
      final choices =
          await (cloud?.calendars() ?? readCalendars(request: request));
      if (!mounted || token != revision) return;
      final subset = choices.where((s) => selected.contains(s.id)).toList();
      final previous = {
        for (final s in sources ?? const <CalendarSource>[]) s.id: s,
      };
      if (choices.map((s) => s.id).toSet().length != choices.length ||
          subset.length != selected.length ||
          subset.any(
            (s) =>
                previous[s.id]?.account != s.account ||
                previous[s.id]?.name != s.name,
          )) {
        throw const FormatException('日历已变化，请重新选择');
      }
      sources = choices;
      if (read && subset.isNotEmpty) {
        final rows =
            await (cloud?.events(subset, date) ?? readEvents(subset, date));
        if (mounted && revision == token) events = rows;
      }
    } catch (e) {
      if (!mounted || token != revision) return;
      sources = null;
      selected.clear();
      if (cloud?.closed == true) cloud = null;
      error = e is FormatException
          ? e.message
          : e is PlatformException
          ? e.message
          : '日历暂不可用';
    } finally {
      if (mounted && token == revision) {
        setState(() {
          busy = false;
          authorizing = false;
        });
      }
    }
  }

  Future<void> permissions(String url) async {
    clear();
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => error = '无法打开授权管理，请检查浏览器');
  }

  Future<void> choose() async {
    final picked = await chooseDay(context, date);
    if (picked != null && mounted) {
      date = picked;
      await load(read: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = events;
    final gaps = rows == null ? <TimeGap>[] : openings(rows, date);
    return Scaffold(
      appBar: AppBar(
        title: const Text('会议日历'),
        actions: [
          IconButton(
            tooltip: '刷新日历',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: busy || (provider != null && cloud == null)
                ? null
                : () => load(read: true),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              children: [
                DropdownButton<CalendarProvider?>(
                  isExpanded: true,
                  value: provider,
                  hint: const Text('系统日历'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('系统日历')),
                    for (final p in CalendarProvider.values)
                      DropdownMenuItem(value: p, child: Text(p.label)),
                  ],
                  onChanged: authorizing
                      ? null
                      : (next) {
                          if (next == provider) return;
                          clear();
                          setState(() => provider = next);
                          if (next == null) load();
                        },
                ),
                if (provider case final p?) ...[
                  Text(
                    '只读 · 离开页面或进入后台即断开，服务商授权保留',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Wrap(
                    children: [
                      if (cloud != null)
                        TextButton.icon(
                          onPressed: clear,
                          icon: const Icon(LucideIcons.unlink),
                          label: const Text('断开连接'),
                        ),
                      TextButton.icon(
                        onPressed: busy
                            ? null
                            : () => permissions(p.permissions),
                        icon: const Icon(LucideIcons.externalLink),
                        label: Text(
                          p == CalendarProvider.google ? '管理授权' : '组织账号授权',
                        ),
                      ),
                      if (p == CalendarProvider.microsoft)
                        TextButton.icon(
                          onPressed: busy
                              ? null
                              : () => permissions(
                                  'https://account.live.com/consent/Manage',
                                ),
                          icon: const Icon(LucideIcons.externalLink),
                          label: const Text('个人账号授权'),
                        ),
                    ],
                  ),
                ],
                TextButton.icon(
                  icon: const Icon(LucideIcons.calendarDays),
                  label: Text(isoDay(date)),
                  onPressed: busy ? null : choose,
                ),
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (sources == null && !busy)
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.calendarCheck),
                    label: Text(
                      provider == null
                          ? '授权读取系统日历'
                          : cloud == null
                          ? '连接 ${provider!.label}'
                          : '重试读取日历',
                    ),
                    onPressed: () => load(request: true),
                  ),
                if (sources?.isEmpty == true) const Text('没有可读取的日历'),
                for (final s in sources ?? const <CalendarSource>[])
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.name),
                    subtitle: Text(s.account),
                    value: selected.contains(s.id),
                    onChanged: busy
                        ? null
                        : (v) => setState(() {
                            if (v == true) {
                              selected.add(s.id);
                            } else {
                              selected.remove(s.id);
                            }
                            events = null;
                          }),
                  ),
                if (sources?.isNotEmpty == true)
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.calendarSearch),
                    label: const Text('查看当日安排'),
                    onPressed: busy || selected.isEmpty
                        ? null
                        : () => load(read: true),
                  ),
                if (rows != null) ...[
                  const Divider(),
                  Text(
                    '可用时段 · 09:00 至 18:00',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    gaps.isEmpty
                        ? '没有连续 30 分钟的空档'
                        : gaps
                              .map(
                                (g) =>
                                    '${clockTime(g.start)} 至 ${clockTime(g.end)}',
                              )
                              .join('、'),
                  ),
                  const Divider(),
                  if (rows.isEmpty) const Text('当天暂无会议'),
                  for (final e in rows)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(e.title),
                      leading: rows.any(e.overlaps)
                          ? Icon(
                              LucideIcons.triangleAlert,
                              color: Theme.of(context).colorScheme.error,
                              semanticLabel: '时间冲突',
                            )
                          : const Icon(LucideIcons.calendar),
                      subtitle: Text(
                        [
                          e.period(date),
                          if (!e.busy) '空闲',
                          if (rows.any(e.overlaps)) '时间冲突',
                          e.source.name,
                          if (e.location.isNotEmpty) e.location,
                        ].join(' · '),
                      ),
                      trailing: IconButton(
                        tooltip: '追加到会议笔记',
                        icon: const Icon(LucideIcons.notebookPen),
                        onPressed: () => Navigator.pop<CalendarNote>(context, (
                          date: date,
                          text: [
                            isoDay(date),
                            e.period(date),
                            e.title,
                            if (e.location.isNotEmpty) e.location,
                            e.source.name,
                          ].join(' · '),
                        )),
                      ),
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
