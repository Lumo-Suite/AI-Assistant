import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'personal_storage.dart';
import 'versions_page.dart';
import 'library_page.dart' show supportsLibrary;

import 'agenda.dart';
import 'itinerary.dart';
import 'itinerary_page.dart';
import 'memory_store.dart';
import 'brief.dart';
import 'daily_alert.dart';
import 'mail_sync.dart';
import 'workflow_page.dart';
import 'care_alerts.dart';
import 'care.dart';
import 'meeting.dart';
import 'automation.dart';
import 'build_feed.dart';
import 'desk.dart';
import 'batch.dart';
import 'remote.dart';
import 'planner.dart';
import 'database_bootstrap_stub.dart'
    if (dart.library.io) 'database_bootstrap_io.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initializeWindowsDatabase();
  LucideIcons.forceCompileTimeTreeShaking();
  if (supportsLibrary) {
    personalPreferences = PersonalStorage.new;
    unawaited(PersonalStorage().retryKeyCleanup());
  }
  runApp(
    Assistant(
      agenda: Agenda(personalPreferences()),
      trips: supportsLibrary ? itineraryStore() : null,
    ),
  );
  startMailSync();
  startSourceSync();
}

class Assistant extends StatelessWidget {
  const Assistant({super.key, required this.agenda, this.trips});
  final MemoryStore? trips;
  final Agenda agenda;
  ThemeData theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff13664f),
      brightness: brightness,
      surface: brightness == Brightness.light
          ? const Color(0xfffcfdfd)
          : const Color(0xff141917),
      primary: brightness == Brightness.light
          ? const Color(0xff09694f)
          : const Color(0xff8fe4c0),
    );
    return ThemeData(
      colorScheme: colors,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant.withValues(alpha: .58),
        thickness: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        scrolledUnderElevation: 0,
      ),
      scaffoldBackgroundColor: colors.surface,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLow,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.primary),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      ),
      listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.zero),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        backgroundColor: colors.surface,
        indicatorColor: colors.primaryContainer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AI Assistant',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    home: Home(agenda: agenda, trips: trips),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, required this.agenda, this.trips});
  final MemoryStore? trips;
  final Agenda agenda;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late final AppLifecycleListener careListener;
  void refreshCare() {
    unawaited(
      CareAlerts.sync(careStore()).then<void>((_) {}, onError: (Object _) {}),
    );
  }

  MemoryStore? get trips => widget.trips;
  List<TravelEvent> events = [];
  bool travelFailed = false;
  int revision = 0;
  Future<void> readTravel() async {
    if (trips == null) return;
    final token = ++revision;
    try {
      final next = travelEvents((await trips!.read()).map(Reservation.decode));
      if (mounted && token == revision) {
        setState(() {
          events = next;
          travelFailed = false;
        });
      }
    } catch (_) {
      if (mounted && token == revision) {
        setState(() {
          events = [];
          travelFailed = true;
        });
      }
    }
  }

  final quick = TextEditingController(),
      search = TextEditingController(),
      draft = TextEditingController();
  int page = 0;
  Scope scope = Scope.all;
  late DateTime selected = today;
  bool revealDone = false;
  ColorScheme get colors => Theme.of(context).colorScheme;
  void choose(DateTime d) => setState(() {
    selected = d;
    revealDone = false;
  });
  void go(int i) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (i == 0 && page == 0) selected = today;
      page = i;
    });
  }

  void feedback(String msg, VoidCallback undo) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          action: SnackBarAction(label: '撤销', onPressed: undo),
        ),
      );
  }

  Future<void> update(Entry before, Entry after) async {
    if (await save([for (final e in entries) e.id == after.id ? after : e]) &&
        mounted) {
      feedback(
        before.done != after.done
            ? (after.done ? '已完成 1 项' : '已恢复待办')
            : '已改至 ${relativeDay(after.date, today)}',
        () {
          save([
            for (final item in entries)
              if (item == after) before else item,
          ]);
        },
      );
    }
  }

  bool failed = false, loaded = false, saving = false;
  bool checkingRules = false;
  final buildFeed = BuildFeed();
  Future<void> checkRules() async {
    bool ready() =>
        mounted &&
        loaded &&
        !saving &&
        ModalRoute.of(context)?.isCurrent == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (checkingRules || !ready() || widget.agenda.workflows.isEmpty) return;
    checkingRules = true;
    try {
      final result = await autoRun(
        widget.agenda,
        ready: ready,
        builds: buildFeed,
      );
      if (result > 0 && mounted) setState(() {});
    } finally {
      checkingRules = false;
    }
  }

  var today = day(DateTime.now());
  late final Timer clock;
  List<Entry> get entries => widget.agenda.entries;
  bool showingBrief = false;
  Future<void> brief() async {
    if (!mounted || showingBrief || !loaded || saving) return;
    showingBrief = true;
    DailyAlert.open.value = false;
    final request = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => Brief(
          agenda: widget.agenda,
          trips: trips,
          save: save,
          edit: (entry) => edit(entry: entry),
        ),
      ),
    );
    showingBrief = false;
    if (mounted && request != null) await ask(request);
  }

  void openAlert() {
    if (DailyAlert.open.value && loaded && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && DailyAlert.open.value) brief();
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  @override
  void initState() {
    super.initState();
    DailyAlert.open.addListener(openAlert);
    itineraryChanges.addListener(readTravel);
    syncChanged.addListener(readTravel);
    readTravel();
    unawaited(DailyAlert.restore().catchError((Object _) {}));
    careListener = AppLifecycleListener(
      onResume: () {
        unawaited(DailyAlert.restore().catchError((Object _) {}));
        if (ModalRoute.of(context)?.isCurrent == true) refreshCare();
      },
    );
    refreshCare();
    load();
    clock = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(checkRules());
      final now = day(DateTime.now());
      if (now != today) {
        setState(() {
          if (selected == today) selected = now;
          today = now;
        });
      }
    });
  }

  Future<void> load() async {
    try {
      await widget.agenda.read();
      if (mounted) setState(() => loaded = true);
      if (mounted) unawaited(checkRules());
      openAlert();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    clock.cancel();
    careListener.dispose();
    DailyAlert.open.removeListener(openAlert);
    itineraryChanges.removeListener(readTravel);
    syncChanged.removeListener(readTravel);
    quick.dispose();
    search.dispose();
    draft.dispose();
    super.dispose();
  }

  void notify(String text) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
  Future<bool> save(List<Entry> next) async {
    if (saving || !loaded) return false;
    setState(() => saving = true);
    try {
      await widget.agenda.replace(next);
      return true;
    } catch (_) {
      if (mounted) notify('保存失败，请检查本机存储');
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> capture() async {
    final raw = quick.text.trim();
    if (raw.isEmpty) {
      await edit();
      return;
    }
    final date = recognize(raw, today);
    final title = date == null ? raw : raw.replaceFirst(datePrefix, '');
    if (title.isEmpty) {
      notify('请输入事项内容');
      return;
    }
    final due = date ?? selected;
    if (await save([Entry(title, due), ...entries]) && mounted) {
      quick.clear();
      FocusScope.of(context).unfocus();
      if (due != selected) notify('已加入 ${label(due)} 的计划');
    }
  }

  Future<void> edit({Entry? entry, String initial = ''}) async {
    final updated = await showModalBottomSheet<Entry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => Editor(
        entry: entry,
        initial: initial,
        initialDate: page == 0 ? selected : today,
      ),
    );
    if (updated == null || !mounted) return;
    if (updated.title.isEmpty) {
      if (await save(entries.where((e) => e.id != updated.id).toList()) &&
          mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('已删除'),
              action: SnackBarAction(
                label: '撤销',
                onPressed: () {
                  if (mounted && !entries.any((e) => e.id == updated.id)) {
                    save([entry!, ...entries]);
                  }
                },
              ),
            ),
          );
      }
    } else {
      if (await save(
            entry == null
                ? [updated, ...entries]
                : [
                    for (final item in entries)
                      if (item.id == updated.id) updated else item,
                  ],
          ) &&
          mounted) {
        notify('已保存到 ${label(updated.date)}');
      }
    }
  }

  Future<void> batch([String initial = '']) async {
    if (!loaded || saving) return;
    final items = await showModalBottomSheet<List<Entry>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => BatchSheet(
        initial: initial,
        date: page == 0 ? selected : today,
        existing: entries,
        onSave: (items) => save([...items, ...entries]),
      ),
    );
    if (items == null || !mounted) return;
    if (page == 0) choose(items.first.date);
    feedback(
      '已添加 ${items.length} 项',
      () => save(entries.where((item) => !items.contains(item)).toList()),
    );
  }

  Future<void> useTemplate(String name) async {
    final extra = await showModalBottomSheet<List<Entry>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          PlanSheet(initialDate: selected, name: name, existing: entries),
    );
    if (extra == null || extra.isEmpty || !mounted) return;
    if (await save([...extra, ...entries]) && mounted) {
      choose(extra.first.date);
      feedback(
        '已添加 ${extra.length} 项',
        () => save(entries.where((item) => !extra.contains(item)).toList()),
      );
    }
  }

  Future<bool> move(Set<String> ids, DateTime target) async {
    final before = {
      for (final e in entries)
        if (ids.contains(e.id) && Scope.late.includes(e, today)) e.id: e,
    };
    if (target.isBefore(today) || before.isEmpty) return false;
    final after = {for (final e in before.values) e.id: e.reschedule(target)};
    if (!await save([for (final e in entries) after[e.id] ?? e]) || !mounted) {
      return false;
    }
    feedback(
      '已改期 ${before.length} 项',
      () => save([
        for (final e in entries)
          if (e == after[e.id]) before[e.id]! else e,
      ]),
    );
    return true;
  }

  Future<void> send(Entry e) => ask(e.title);
  Future<void> ask(String value) async {
    if (value.isEmpty) {
      go(3);
      return;
    }
    if (draft.text.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('替换电脑页草稿？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('替换'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    draft.text = value;
    go(3);
  }

  Widget heading(String text, {Widget? action, Color? color}) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
  Widget task(Entry e, {bool showDate = false}) {
    final lateItem = !e.done && e.date.isBefore(today);
    final target = e.date.isBefore(today) ? today : day(e.date, 1);
    return ListTile(
      key: ValueKey(e.id),
      horizontalTitleGap: 6,
      minVerticalPadding: 6,
      leading: Checkbox(
        semanticLabel: e.done ? '恢复 ${e.title}' : '完成 ${e.title}',
        shape: const CircleBorder(),
        value: e.done,
        onChanged: saving ? null : (_) => update(e, e.toggle()),
      ),
      title: Text(
        e.title,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: e.done ? colors.onSurfaceVariant : null,
          decoration: e.done ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: showDate
          ? Text(
              relativeDay(e.date, today),
              style: TextStyle(
                color: lateItem ? colors.error : colors.onSurfaceVariant,
                fontSize: 13,
              ),
            )
          : null,
      onTap: saving ? null : () => edit(entry: e),
      trailing: PopupMenuButton<String>(
        tooltip: '事项操作',
        enabled: !saving,
        icon: const Icon(LucideIcons.ellipsis, size: 20),
        itemBuilder: (_) => [
          if (!e.done)
            PopupMenuItem(
              value: 'later',
              child: Text('移到${relativeDay(target, today)}'),
            ),
          const PopupMenuItem(value: 'date', child: Text('选择日期')),
          const PopupMenuItem(value: 'edit', child: Text('编辑事项')),
          if (!kIsWeb)
            const PopupMenuItem(value: 'send', child: Text('转到电脑页草稿')),
        ],
        onSelected: (action) async {
          switch (action) {
            case 'later':
              await update(e, e.reschedule(target));
            case 'date':
              final d = await chooseDay(context, e.date);
              if (d != null && mounted && d != e.date) {
                await update(e, e.reschedule(d));
              }
            case 'edit':
              await edit(entry: e);
            case 'send':
              await send(e);
          }
        },
      ),
    );
  }

  Widget templateList() => Column(
    children: [
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            icon: const Icon(LucideIcons.notebookPen),
            label: const Text('会议与报告'),
            onPressed: saving
                ? null
                : () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          MeetingPage(agenda: widget.agenda, save: save),
                    ),
                  ),
          ),
          if (widget.agenda.preferences is PersonalStorage)
            IconButton(
              tooltip: '日程历史版本',
              icon: const Icon(LucideIcons.history),
              onPressed: saving || checkingRules
                  ? null
                  : () async {
                      final restored = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => VersionsPage(
                            store: widget.agenda.preferences as PersonalStorage,
                            slot: Agenda.key,
                          ),
                        ),
                      );
                      if (restored == true && mounted) {
                        ScaffoldMessenger.of(context).clearSnackBars();
                        setState(() => loaded = false);
                        await load();
                      }
                    },
            ),
          TextButton.icon(
            icon: const Icon(LucideIcons.workflow),
            label: const Text('自动化规则'),
            onPressed: saving
                ? null
                : () async {
                    await Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => WorkflowPage(
                          agenda: widget.agenda,
                          builds: buildFeed,
                        ),
                      ),
                    );
                    if (mounted) setState(() {});
                  },
          ),
        ],
      ),
      heading('常用清单'),
      for (final (i, name) in templates.keys.indexed)
        ListTile(
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: [
                colors.primaryContainer,
                colors.secondaryContainer,
                colors.tertiaryContainer,
              ][i],
            ),
            child: Icon(
              [
                LucideIcons.planeTakeoff,
                LucideIcons.mail,
                LucideIcons.folderGit2,
              ][i],
              color: [
                colors.onPrimaryContainer,
                colors.onSecondaryContainer,
                colors.onTertiaryContainer,
              ][i],
              size: 21,
            ),
          ),
          title: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${templates[name]!.length} 项',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              const Icon(LucideIcons.chevronRight, size: 18),
            ],
          ),
          onTap: saving ? null : () => useTemplate(name),
        ),
    ],
  );
  Widget empty(String text, IconData icon) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 22, color: colors.primary),
        const SizedBox(width: 10),
        Flexible(
          child: Text(text, style: TextStyle(color: colors.onSurfaceVariant)),
        ),
      ],
    ),
  );
  Widget allItems() {
    final query = search.text.trim().toLowerCase();
    final results =
        entries
            .where(
              (e) =>
                  scope.includes(e, today) &&
                  e.title.toLowerCase().contains(query),
            )
            .toList()
          ..sort(
            (a, b) => a.done != b.done
                ? (a.done ? 1 : -1)
                : a.done
                ? b.date.compareTo(a.date)
                : a.date.compareTo(b.date),
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 64),
      children: [
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(LucideIcons.search, size: 19),
            hintText: '搜索全部事项',
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜索',
                    icon: const Icon(LucideIcons.x),
                    onPressed: () => setState(search.clear),
                  ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 4,
          children: [
            for (final s in Scope.values)
              ChoiceChip(
                label: Text(s.title),
                selected: scope == s,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                onSelected: (_) => setState(() => scope = s),
              ),
          ],
        ),
        if (results.isEmpty)
          empty(query.isEmpty ? '暂无事项' : '没有匹配的事项', LucideIcons.inbox),
        for (final e in results) task(e, showDate: true),
      ],
    );
  }

  Widget schedule(bool wide) {
    final journeys = events.where((e) => e.date == selected).toList();
    final due = entries.where((e) => e.date == selected).toList();
    final done = due.where((e) => e.done);
    final active = entries.where((e) => !e.done).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final overdue = active.where((e) => e.date.isBefore(today));
    final upcoming = active.where((e) => e.date.isAfter(selected));
    final parsed = recognize(quick.text, today);
    final side = [
      if (upcoming.isNotEmpty) ...[
        heading(
          '接下来',
          action: TextButton(
            onPressed: () {
              scope = Scope.open;
              search.clear();
              go(1);
            },
            child: const Text('查看全部'),
          ),
        ),
        for (final e in upcoming.take(3)) task(e, showDate: true),
        const Divider(),
      ],
      templateList(),
    ];
    final body = [
      WeekStrip(
        selected: selected,
        today: today,
        marked: {...active.map((e) => e.date), ...events.map((e) => e.date)},
        choose: choose,
      ),
      const SizedBox(height: 18),
      TextField(
        controller: quick,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => capture(),
        readOnly: saving,
        maxLength: 500,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          counterText: '',
          hintText: selected == today ? '记一件事…' : '添加到 ${label(selected)}',
          helperText: parsed == null ? null : '计划在 ${label(parsed)}',
          prefixIcon: const Icon(LucideIcons.notebookPen, size: 19),
          suffixIcon: IconButton.filled(
            tooltip: '添加',
            onPressed: saving ? null : capture,
            icon: Icon(LucideIcons.plus, size: 20, color: colors.onPrimary),
          ),
        ),
      ),
      if (selected == today && overdue.isNotEmpty) ...[
        heading(
          '已逾期 · ${overdue.length}',
          color: colors.error,
          action: TextButton(
            onPressed: () {
              scope = Scope.late;
              search.clear();
              go(1);
            },
            child: const Text('查看全部'),
          ),
        ),
        for (final e in overdue.take(2)) task(e, showDate: true),
      ],
      heading(
        '${relativeDay(selected, today)}安排',
        action: due.isEmpty
            ? null
            : Text(
                '${done.length} / ${due.length} 已完成',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
              ),
      ),
      if (due.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: LinearProgressIndicator(
            value: done.length / due.length,
            borderRadius: BorderRadius.circular(2),
            backgroundColor: colors.surfaceContainerHighest,
          ),
        ),
      if (travelFailed)
        ListTile(
          title: const Text('行程读取失败'),
          trailing: const Icon(LucideIcons.refreshCw),
          onTap: readTravel,
        ),
      for (final event in journeys)
        TravelEventTile(event: event, store: trips!),
      if (done.length == due.length && journeys.isEmpty)
        empty(
          due.isEmpty ? '暂无安排' : '当日事项已完成',
          due.isEmpty ? LucideIcons.calendarCheck : LucideIcons.circleCheck,
        ),
      for (final e in due.where((e) => !e.done)) task(e),
      if (done.isNotEmpty) ...[
        TextButton.icon(
          onPressed: () => setState(() => revealDone = !revealDone),
          icon: Icon(revealDone ? Icons.expand_less : Icons.expand_more),
          label: Text('已完成 · ${done.length}'),
        ),
        if (revealDone)
          for (final e in done) task(e),
      ],
    ];
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(28, 8, 28, 64),
              children: body,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            flex: 3,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 64),
              children: side,
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 52),
      children: [...body, const Divider(), ...side],
    );
  }

  @override
  Widget build(BuildContext context) {
    const labels = ['日程', '清单', '助理', '电脑'];
    const icons = [
      LucideIcons.calendarDays,
      LucideIcons.listChecks,
      LucideIcons.sparkles,
      LucideIcons.monitorSmartphone,
    ];
    final count = kIsWeb ? 3 : 4;
    final width = MediaQuery.sizeOf(context).width;
    final rail = width >= 760;
    final wide = width >= 1000;
    final content = IndexedStack(
      index: page == 3 ? 1 : 0,
      children: [
        loaded
            ? KeyedSubtree(
                key: ValueKey(page),
                child: page == 2
                    ? Desk(
                        entries: entries,
                        today: today,
                        batch: batch,
                        ask: ask,
                        move: move,
                      )
                    : page == 1
                    ? allItems()
                    : schedule(wide),
              )
            : Center(
                child: failed
                    ? TextButton(onPressed: load, child: const Text('读取失败，重试'))
                    : const CircularProgressIndicator(),
              ),
        RemotePanel(
          buildFeed: buildFeed,
          onBuildFailure: checkRules,
          draft: draft,
          saveResult: (text) => edit(initial: text),
          splitResult: batch,
        ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                LucideIcons.sparkles,
                size: 19,
                color: colors.onPrimary,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                ['AI Assistant', '全部事项', '个人助理', '连接电脑'][page],
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (loaded)
            IconButton(
              tooltip: '消息中心',
              onPressed: saving ? null : brief,
              icon: Badge.count(
                count: upcoming(entries, today).length,
                isLabelVisible: upcoming(entries, today).isNotEmpty,
                child: const Icon(LucideIcons.bell, size: 22),
              ),
            ),
          if (page < 2 && loaded)
            IconButton(
              tooltip: '批量添加',
              onPressed: saving ? null : () => batch(),
              icon: const Icon(LucideIcons.listChecks, size: 22),
            ),
          if (page < 2 && loaded)
            IconButton(
              tooltip: '新建事项',
              onPressed: saving ? null : () => edit(),
              icon: const Icon(LucideIcons.calendarPlus, size: 22),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Row(
          children: [
            if (rail) ...[
              NavigationRail(
                selectedIndex: page,
                onDestinationSelected: go,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (int i = 0; i < count; i++)
                    NavigationRailDestination(
                      icon: Icon(icons[i]),
                      label: Text(labels[i]),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: page == 0 && wide ? 1160 : 720,
                  ),
                  child: content,
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: rail
          ? null
          : NavigationBar(
              selectedIndex: page,
              onDestinationSelected: go,
              destinations: [
                for (int i = 0; i < count; i++)
                  NavigationDestination(icon: Icon(icons[i]), label: labels[i]),
              ],
            ),
    );
  }
}
