import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'agenda.dart';
import 'ledger.dart';
import 'health_page.dart';
import 'itinerary_page.dart';
import 'library_page.dart';
import 'planner.dart';
import 'source_page.dart';
import 'travel_translate.dart';

class Desk extends StatefulWidget {
  const Desk({
    super.key,
    required this.entries,
    required this.today,
    required this.batch,
    required this.ask,
    required this.move,
  });
  final List<Entry> entries;
  final DateTime today;
  final ValueChanged<String> batch, ask;
  final Future<bool> Function(Set<String>, DateTime) move;
  @override
  State<Desk> createState() => _DeskState();
}

class _DeskState extends State<Desk> {
  final input = TextEditingController();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void open(ActionKind kind, [String query = '']) {
    FocusScope.of(context).unfocus();
    if (kind == ActionKind.money) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LedgerPage(query: query)),
      );
      return;
    }
    if (kind == ActionKind.tasks) {
      widget.batch(query.replaceFirst(RegExp('^(记下|提醒我|待办)'), '').trim());
      return;
    }
    if (kind == ActionKind.ask && !kIsWeb) {
      widget.ask(query);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => WorkSheet(
        kind: kind,
        entries: widget.entries,
        today: widget.today,
        query: query,
        move: widget.move,
      ),
    );
  }

  void run() {
    final query = input.text.trim();
    if (supportsLibrary &&
        RegExp('搜索资料|查记忆|保修|合作约定|合同.{0,8}到期|上次.{0,12}酒店|座位偏好|酒店偏好')
            .hasMatch(query)) {
      library(query.replaceFirst(RegExp('^(搜索资料|查记忆)'), '').trim());
      return;
    }
    if (query.isNotEmpty) open(route(query), query);
  }

  void library(String query) {
    FocusScope.of(context).unfocus();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => LibraryPage(entries: widget.entries, initial: query),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final today = widget.today;
    final due = widget.entries.where((e) => !e.done && e.date == today).length;
    final lateCount = widget.entries
        .where((e) => Scope.late.includes(e, today))
        .length;
    final options = <ActionKind, (IconData, String)>{
      ActionKind.money: (LucideIcons.wallet, '收支与预算'),
      ActionKind.brief: (LucideIcons.calendarDays, '今天 $due 项待办'),
      ActionKind.move: (LucideIcons.calendarClock, '$lateCount 项逾期'),
      ActionKind.tasks: (LucideIcons.listChecks, '批量添加'),
      ActionKind.mail: (LucideIcons.mail, '系统邮箱'),
      ActionKind.map: (LucideIcons.mapPin, 'Google 地图'),
      ActionKind.hotel: (LucideIcons.hotel, 'Booking.com'),
      ActionKind.flight: (LucideIcons.plane, 'Google 航班'),
      ActionKind.split: (LucideIcons.calculator, '本机计算'),
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
      children: [
        TextField(
          controller: input,
          onSubmitted: (_) => run(),
          textInputAction: TextInputAction.go,
          decoration: InputDecoration(
            hintText: '明天有什么安排？',
            suffixIcon: IconButton.filled(
              tooltip: '处理请求',
              onPressed: run,
              icon: Icon(
                LucideIcons.arrowUp,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (supportsLibrary)
          ListTile(
            leading: const Icon(LucideIcons.bookOpen),
            title: const Text('记忆与资料'),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => library(input.text.trim()),
          ),
        if (supportsLibrary)
          ListTile(
            leading: const Icon(LucideIcons.rss),
            title: const Text('动态监测'),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const SourcePage()),
            ),
          ),
        if (!kIsWeb &&
            [
              TargetPlatform.iOS,
              TargetPlatform.android,
            ].contains(defaultTargetPlatform))
          ListTile(
            leading: const Icon(LucideIcons.heartPulse),
            title: const Text('健康趋势'),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const HealthPage()),
            ),
          ),
        if (supportsLibrary)
          ListTile(
            leading: const Icon(LucideIcons.plane),
            title: const Text('行程订单'),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const ItineraryPage()),
            ),
          ),
        if (supportsLibrary)
          ListTile(
            leading: const Icon(LucideIcons.languages),
            title: const Text('旅行翻译'),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const TravelTranslate()),
            ),
          ),
        if (!kIsWeb)
          ListTile(
            leading: const Icon(LucideIcons.sparkles),
            title: const Text('交给电脑助理'),
            trailing: const Icon(LucideIcons.arrowRight, size: 18),
            onTap: () => widget.ask(input.text.trim()),
          ),
        const Divider(),
        for (final option in options.entries)
          ListTile(
            leading: Icon(
              option.value.$1,
              color: Theme.of(context).colorScheme.primary,
              size: 21,
            ),
            title: Text(option.key.title),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  option.value.$2,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(width: 5),
                const Icon(LucideIcons.chevronRight, size: 16),
              ],
            ),
            onTap: () => open(option.key),
          ),
      ],
    );
  }
}

class WorkSheet extends StatefulWidget {
  const WorkSheet({
    super.key,
    required this.kind,
    required this.entries,
    required this.today,
    required this.query,
    required this.move,
  });
  final ActionKind kind;
  final List<Entry> entries;
  final DateTime today;
  final String query;
  final Future<bool> Function(Set<String>, DateTime) move;
  @override
  State<WorkSheet> createState() => _WorkSheetState();
}

class _WorkSheetState extends State<WorkSheet> {
  final main = TextEditingController(),
      detail = TextEditingController(),
      body = TextEditingController();
  final selected = <String>{};
  late DateTime start, end;
  ActionKind get kind => widget.kind;
  String output = '';
  bool working = false;
  @override
  void initState() {
    super.initState();
    final q = widget.query;
    start = recognize(q, widget.today) ?? widget.today;
    end = day(start, 1);
    if (kind == ActionKind.split) {
      main.text = RegExp(r'(\d+(?:\.\d+)?)\s*元').firstMatch(q)?[1] ?? '';
      detail.text = RegExp(r'(\d+)\s*人').firstMatch(q)?[1] ?? '';
    }
    if (kind == ActionKind.hotel || kind == ActionKind.map) {
      main.text = q
          .replaceFirst(datePrefix, '')
          .replaceFirst(RegExp('^(帮我)?(找酒店|查酒店|订酒店|查地点|地图|导航到|导航)'), '')
          .trim();
    }
    if (kind == ActionKind.mail) {
      body.text = q
          .replaceFirst(RegExp('^(帮我)?(写邮件|起草邮件|写封邮件|回邮件)'), '')
          .trim();
    }
  }

  @override
  void dispose() {
    main.dispose();
    detail.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> run() async {
    setState(() {
      working = true;
      output = '';
    });
    try {
      if (kind == ActionKind.move) {
        if (await widget.move(selected, start) && mounted) {
          Navigator.pop(context);
        }
        return;
      }
      if (kind == ActionKind.split) {
        output = splitAmount(main.text, detail.text);
        return;
      }
      final uri = destination(
        kind,
        value: main.text,
        detail: detail.text,
        body: body.text,
        start: start,
        end: end,
        now: DateTime.now(),
      );
      final ok = await launchUrl(
        uri,
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
      if (!ok) output = '没有可用的应用，请检查默认设置';
    } on FormatException catch (e) {
      output = e.message;
    } catch (_) {
      output = '无法打开服务，请检查应用或浏览器设置';
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget field(
    String label,
    TextEditingController controller, {
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      minLines: lines,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) {
        if (output.isNotEmpty) setState(() => output = '');
      },
    ),
  );
  Widget dateField(String name, bool first) => TextButton.icon(
    icon: const Icon(LucideIcons.calendarDays, size: 18),
    onPressed: () async {
      final d = await chooseDay(context, first ? start : end);
      if (d != null && mounted) {
        setState(() {
          output = '';
          if (first) {
            start = d;
            if (!end.isAfter(d)) end = day(d, 1);
          } else {
            end = d;
          }
        });
      }
    },
    label: Text('$name  ${isoDay(first ? start : end)}'),
  );
  @override
  Widget build(BuildContext context) {
    final brief = kind == ActionKind.brief,
        move = kind == ActionKind.move,
        mail = kind == ActionKind.mail,
        hotel = kind == ActionKind.hotel,
        flight = kind == ActionKind.flight,
        split = kind == ActionKind.split;
    final entries = widget.entries
        .where(
          (e) => move ? Scope.late.includes(e, widget.today) : e.date == start,
        )
        .toList();
    final label = switch (kind) {
      ActionKind.map => '在 Google 地图搜索',
      ActionKind.hotel => '在 Booking.com 查询',
      ActionKind.flight => '在 Google 航班查询',
      ActionKind.mail => '打开邮件草稿',
      ActionKind.move => '改期 ${selected.length} 项',
      ActionKind.split => '计算',
      _ => '',
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    kind == ActionKind.ask ? '本机暂不支持此请求' : kind.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(LucideIcons.x),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (brief || move) ...[
              DateActions(
                date: start,
                choose: (d) => setState(() => start = d),
              ),
              if (entries.isEmpty) Text(move ? '没有逾期事项' : '当天没有安排'),
              for (final e in entries)
                if (move)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.title),
                    subtitle: Text(isoDay(e.date)),
                    value: selected.contains(e.id),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        selected.add(e.id);
                      } else {
                        selected.remove(e.id);
                      }
                    }),
                  )
                else
                  ListTile(
                    leading: Icon(
                      e.done ? LucideIcons.circleCheck : LucideIcons.circle,
                    ),
                    title: Text(e.title),
                  ),
            ] else if (kind != ActionKind.ask) ...[
              field(
                mail
                    ? '收件地址'
                    : hotel
                    ? '目的地 · 1 人 1 间'
                    : flight
                    ? '出发地'
                    : split
                    ? '金额（元）'
                    : '地点',
                main,
              ),
              if (flight || mail || split)
                field(
                  mail
                      ? '主题'
                      : flight
                      ? '目的地'
                      : '人数',
                  detail,
                ),
              if (mail) field('正文', body, lines: 4),
              if (hotel || flight) dateField(hotel ? '入住' : '出发', true),
              if (hotel) dateField('退房', false),
            ],
            if (output.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SelectableText(
                  output,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            if (label.isNotEmpty)
              FilledButton.icon(
                onPressed:
                    working ||
                        move &&
                            (selected.isEmpty || start.isBefore(widget.today))
                    ? null
                    : run,
                icon: Icon(
                  move || split ? LucideIcons.check : LucideIcons.arrowUpRight,
                  size: 18,
                ),
                label: Text(label),
              ),
          ],
        ),
      ),
    );
  }
}
