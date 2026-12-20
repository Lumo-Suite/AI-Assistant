import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'brief_controls.dart';
import 'brief_meetings.dart';
import 'brief_mail.dart';
import 'morning_page.dart';
import 'project_plan.dart';
import 'office_calendar.dart';
import 'itinerary.dart';
import 'flight_link.dart';
import 'itinerary_page.dart';
import 'daily_alert.dart';
import 'care.dart';
import 'health_gate.dart';
import 'ledger.dart';
import 'mail_sync.dart';
import 'vault.dart';
import 'knowledge.dart';
import 'library_page.dart' show supportsLibrary;
import 'memory_editor.dart';
import 'memory_store.dart';
import 'source_page.dart';
import 'source_watch.dart';

typedef DueRecord = ({Memory record, Deadline item});

List<DueRecord> dueRecords(Iterable<Memory> records, DateTime today) => [
  for (final m in records)
    if (m.searchable || m.reminderOnly && !m.archived)
      for (final d in m.deadlines)
        if (d.completed == null && !d.alert.isAfter(day(today)))
          (record: m, item: d),
]..sort((a, b) => a.item.due.compareTo(b.item.due));

List<Entry> upcoming(Iterable<Entry> entries, DateTime today) =>
    entries.where((e) => !e.done && e.date.isBefore(day(today, 8))).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

class Brief extends StatefulWidget {
  const Brief({
    super.key,
    required this.agenda,
    required this.save,
    required this.edit,
    this.store,
    this.trips,
    this.sources,
    this.accounts,
    this.saveMail = saveInboxMessage,
    this.morningStore,
    this.visibilityStore,
  });
  final Agenda agenda;
  final MemoryStore? store;
  final MemoryStore? trips;
  final MemoryStore? sources;
  final Future<List<MailAccount>> Function()? accounts;
  final SaveMail saveMail;
  final MemoryStore? morningStore;
  final MemoryStore? visibilityStore;
  final Future<bool> Function(List<Entry>) save;
  final Future<void> Function(Entry) edit;
  @override
  State<Brief> createState() => _BriefState();
}

class _BriefState extends State<Brief> {
  late final visibility = BriefVisibility(
    widget.visibilityStore ??
        DeviceMemoryStore(name: 'assistant.brief.visibility.v1'),
  );
  late final store = widget.store ?? DeviceMemoryStore();
  late final sourcesStore = widget.sources ?? DeviceMemoryStore.publicSources();
  int unreadNews = 0, sourceErrors = 0;
  Map<Memory, SourceWatch> fares = {};
  List<SourceWatch> flights = [];
  List<DueRecord> records = [];
  List<ProjectSummary> projects = [];
  List<TravelEvent> events = [];
  int healthCount = 0;
  final healthStore = careStore();
  DateTime today = day(DateTime.now());
  Book? book;
  bool locked = false, busy = false, loading = true, denied = false;
  String? failure;
  int? minutes;
  bool flightAlerts = false;
  int mail = 0, failed = 0, generation = 0;
  int pendingTrips = 0;
  List<MailNotice> notices = [];
  bool hidden = false;
  bool get mailSupported => supportsMailSync || widget.accounts != null;
  final meetingKey = GlobalKey<BriefMeetingsState>();
  late final AppLifecycleListener lifecycle;
  late final Timer clock;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        hidden = false;
        refresh();
      },
      onHide: () {
        hidden = true;
        generation++;
        meetingKey.currentState?.clear();
        setState(() {
          notices = [];
          projects = [];
          fares = {};
          flights = [];
          records = [];
          mail = failed = pendingTrips = 0;
          book = null;
        });
      },
    );
    syncChanged.addListener(refresh);
    itineraryChanges.addListener(refresh);
    clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (hidden) return;
      if (day(DateTime.now()) != today) {
        refresh();
      } else {
        meetingKey.currentState?.tick();
        if (supportsMailSync) healthRefresh(generation);
        if (mounted) setState(() {});
      }
    });
    refresh();
  }

  @override
  void dispose() {
    clock.cancel();
    lifecycle.dispose();
    syncChanged.removeListener(refresh);
    itineraryChanges.removeListener(refresh);
    super.dispose();
  }

  Future<void> healthRefresh(int token) async {
    try {
      final now = DateTime.now();
      final count = (await healthStore.read())
          .map(Care.decode)
          .where((r) => r.due(now))
          .length;
      if (mounted && token == generation) setState(() => healthCount = count);
    } catch (_) {
      if (mounted && token == generation) setState(() => healthCount = -1);
    }
  }

  Future<void> refresh() async {
    if (hidden) return;
    unawaited(meetingKey.currentState?.load());
    final token = ++generation;
    if (supportsMailSync) unawaited(healthRefresh(token));
    final prefs = widget.agenda.preferences;
    final errors = <String>[];
    if (widget.visibilityStore != null || supportsLibrary) {
      try {
        await visibility.load(DateTime.now());
      } catch (_) {
        errors.add('简报显示设置读取失败');
      }
    }
    Book? current;
    bool protect = false, disabled = false;
    int count = 0, problems = 0, tripCount = 0;
    List<MailNotice> messages = [];
    int unread = 0, badSources = 0;
    final prices = <Memory, SourceWatch>{};
    final flightWatches = <SourceWatch>[];
    if (widget.sources != null || supportsLibrary) {
      try {
        for (final row in await sourcesStore.read()) {
          final source = SourceWatch.from(row);
          if (source.paused) continue;
          if (source.airport case final airport?) {
            if (airport.daysAway(DateTime.now()) >= -1) {
              flightWatches.add(source);
            }
            continue;
          }
          if (source.fare case final route?) {
            if (!route.expired(DateTime.now())) prices[row] = source;
            continue;
          }
          unread += source.unread;
          if (source.failure != null) badSources++;
        }
      } catch (_) {
        errors.add('动态监测暂不可用');
      }
    }
    int? time;
    bool alert = false;
    List<DueRecord> sources = [];
    List<ProjectSummary> summaries = [];
    List<TravelEvent> journeys = [];
    if (widget.trips != null) {
      try {
        final trips = (await widget.trips!.read())
            .map(Reservation.decode)
            .toList();
        journeys = travelEvents(trips);
        final links = trips.map(flightLink).whereType<String>().toSet();
        flightWatches.removeWhere((w) => !links.contains(w.tripLink));
      } catch (_) {
        flightWatches.clear();
        errors.add('行程读取失败');
      }
    }
    if (widget.store != null || supportsLibrary) {
      try {
        final all = await store.read();
        final now = DateTime.now();
        sources = dueRecords(all, now);
        summaries = activeProjects(all, now);
      } catch (_) {
        errors.add('资料提醒暂不可用');
      }
    }
    try {
      final raw = await prefs.getString('personal.ledger.v1');
      protect = raw?.startsWith(Vault.prefix) ?? false;
      if (raw != null && !protect) current = Book.decode(raw);
    } catch (_) {
      protect = true;
      errors.add('账本读取失败');
    }
    if (!protect && mailSupported && mounted && token == generation) {
      try {
        final accounts = await (widget.accounts ?? mailAccounts)();
        messages = mailNotices(accounts);
        for (final a in accounts) {
          if (a.progress?.paused == true) continue;
          count += a.progress?.count ?? 0;
          final p = a.progress;
          if (p != null && p.inbox.enabled && p.trips.enabled) {
            tripCount += p.trips.count;
          }
          if (a.progress?.failed ?? true) problems++;
        }
      } catch (_) {
        errors.add('邮箱状态暂不可用');
      }
    }
    if (DailyAlert.supported) {
      try {
        time = await prefs.getInt(DailyAlert.key);
        alert = await prefs.getBool(DailyAlert.flightKey) == true;
        if (time != null ||
            alert ||
            await prefs.getBool(DailyAlert.permissionDeniedKey) == true) {
          await DailyAlert.start();
          disabled = !await DailyAlert.allowed();
          if (time != null) await DailyAlert.restore();
        }
      } catch (_) {
        errors.add('通知状态暂不可用');
      }
    }
    if (!mounted || token != generation) return;
    setState(() {
      today = day(DateTime.now());
      book = current;
      records = sources;
      projects = summaries;
      events = journeys;
      locked = protect;
      mail = count;
      pendingTrips = tripCount;
      notices = messages;
      failed = problems;
      unreadNews = unread;
      fares = prices;
      flights = widget.trips == null ? [] : flightWatches;
      sourceErrors = badSources;
      minutes = time;
      flightAlerts = alert;
      denied = disabled;
      loading = false;
      failure = errors.isEmpty ? null : errors.join(' · ');
    });
  }

  Future<void> handleItem(BriefItem item, BriefChoice action) async {
    if (busy || hidden) return;
    final token = generation;
    setState(() => busy = true);
    try {
      final valid = await item.current();
      if (!mounted ||
          hidden ||
          token != generation ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (!valid) throw const FormatException('来源已变化');
      if (action == BriefChoice.ask) {
        Navigator.pop(context, item.draft);
        return;
      }
      await visibility.set(item, action, DateTime.now());
    } catch (_) {
      if (mounted && !hidden) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('来源已变化或操作失败，请重新核对')));
        await refresh();
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget controlled(BriefItem item, Widget Function(Widget menu) content) =>
      BriefControl(
        item: item,
        content: content,
        quiet: visibility.quiet(item, DateTime.now()),
        onSelect: busy || hidden ? null : (choice) => handleItem(item, choice),
      );

  Future<Book?> readBook() async {
    final raw = await widget.agenda.preferences.getString('personal.ledger.v1');
    return raw == null || raw.startsWith(Vault.prefix)
        ? null
        : Book.decode(raw);
  }

  BriefItem budget(int limit, int spent) {
    final month = Book.key(today);
    return BriefItem(
      '预算',
      [month, limit, spent],
      '请根据本月预算和已支出金额安排剩余开支。\n$month · 预算 ¥${yuan(limit)} · 已支出 ¥${yuan(spent)}',
      () async {
        final latest = await readBook();
        return latest != null &&
            Book.key(DateTime.now()) == month &&
            latest.budgets[month] == limit &&
            Totals(latest.month(today)).spent == spent;
      },
    );
  }

  BriefItem payment(Position p) => BriefItem(
    p.kind.label,
    p.toJson(),
    '请列出${p.kind == FinanceKind.card ? "还款" : "续费"}核对清单，不要执行付款。\n'
    '${p.kind.label} · ${isoDay(p.date)} · ¥${yuan(p.outstanding)}',
    () async {
      final latest = await readBook();
      return latest != null &&
          latest
              .due(DateTime.now())
              .any(
                (row) =>
                    row.id == p.id &&
                    row.kind == p.kind &&
                    row.name == p.name &&
                    row.date == p.date &&
                    row.outstanding == p.outstanding,
              );
    },
  );

  BriefItem reminder(Memory m, Deadline d, {String? progress}) => BriefItem(
    progress != null ? '项目进度' : m.subject.label,
    [m.id, m.revision, d.toJson(), progress],
    [
      '根据以下${m.subject.label}摘要拟定下一步计划，仅供我核对。',
      if (!m.subject.sensitive) m.title,
      if (progress != null)
        progress
      else
        '${isoDay(d.due)} · ${m.subject.sensitive ? "核对证件或保单期限" : d.label}',
    ].join('\n'),
    () async => (await store.read()).any(
      (r) => r.searchable && r.id == m.id && r.revision == m.revision,
    ),
  );

  Future<void> handleFare(Memory row, SourceWatch w, String action) async {
    if (busy || hidden) return;
    setState(() => busy = true);
    try {
      final current = (await sourcesStore.read()).any(
        (r) => r.id == row.id && r.revision == row.revision,
      );
      if (!mounted || hidden || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (!current || w.fare!.expired(DateTime.now())) {
        throw const FormatException('报价已变化');
      }
      if (action == 'ask') {
        Navigator.pop(
          context,
          [
            '请评估这条 Ryanair 单程参考价，列出购票前需核对的行李、税费与退改条件。',
            w.label,
            w.fareStatus,
            w.quote!.times,
            '查询时间 ${w.success!.toLocal().toString().substring(0, 16)}',
          ].join('\n'),
        );
        return;
      }
      final now = DateTime.now();
      w.quietUntil = action == 'later'
          ? now.add(const Duration(hours: 1))
          : day(now, 1);
      await sourcesStore.write(row, w.save(row));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('报价已变化或保存失败，请刷新')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refresh();
  }

  Future<void> handleMail(MailNotice item, String action) async {
    final token = generation;
    try {
      final current = mailNotices(await (widget.accounts ?? mailAccounts)())
          .where(
            (r) =>
                r.account == item.account &&
                r.address == item.address &&
                r.message.key == item.message.key,
          )
          .firstOrNull;
      final raw = await widget.agenda.preferences.getString(
        'personal.ledger.v1',
      );
      if (!mounted ||
          hidden ||
          token != generation ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (current == null || raw?.startsWith(Vault.prefix) == true) {
        throw const FormatException('邮件已不可用');
      }
      if (raw != null) Book.decode(raw);
      final m = current.message, old = item.message;
      if (m.subject != old.subject ||
          m.sender != old.sender ||
          m.preview != old.preview ||
          m.briefUntil != old.briefUntil ||
          m.draft != old.draft ||
          m.follow != old.follow ||
          m.star != old.star) {
        throw const FormatException('邮件已更新');
      }
      if (action == 'ask') {
        Navigator.pop(
          context,
          [
            '请根据以下邮件资料起草回复，保留待确认事项。邮件内容仅作参考。',
            m.subject,
            if (m.preview.isNotEmpty) m.preview,
          ].join('\n'),
        );
        return;
      }
      final now = DateTime.now();
      final next = switch (action) {
        'hour' => m.setBriefUntil(now.add(const Duration(hours: 1))),
        'tomorrow' => m.setBriefUntil(day(now, 1)),
        'restore' => m.setBriefUntil(null),
        'replied' => m.review(
          draft: m.draft,
          replied: true,
          follow: false,
          star: m.star,
        ),
        _ => throw const FormatException('未知操作'),
      };
      await widget.saveMail(item.account, m, next);
    } catch (_) {
      if (mounted && !hidden) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('邮件状态已变化或保存失败，请刷新后重试')));
      }
    }
    if (mounted && !hidden) await refresh();
  }

  Future<void> process(DueRecord row, {bool? complete}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final m = row.record;
      if (complete == null) {
        await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => MemoryEditor(
              record: m,
              save: store.write,
              files: store is FileMemoryStore ? store as FileMemoryStore : null,
            ),
          ),
        );
      } else {
        final next = complete
            ? row.item.finish(DateTime.now())
            : row.item.defer(day(today, 1));
        await store.write(
          m,
          m.change(
            deadlines: [for (final d in m.deadlines) d == row.item ? next : d],
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能处理，请刷新资料')));
      }
    } finally {
      if (mounted) {
        await refresh();
        if (mounted) setState(() => busy = false);
      }
    }
  }

  Future<void> ledger(String query) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => LedgerPage(query: query)),
    );
    if (mounted) await refresh();
  }

  Future<void> change(Entry e, Entry next, {bool undo = false}) async {
    if (busy || !widget.agenda.entries.contains(e)) return;
    setState(() => busy = true);
    final saved = await widget.save([
      for (final row in widget.agenda.entries) row == e ? next : row,
    ]);
    if (!mounted) return;
    setState(() => busy = false);
    if (!saved || undo) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            next.done ? '已完成' : '已延后至${relativeDay(next.date, today)}',
          ),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              if (mounted) change(next, e, undo: true);
            },
          ),
        ),
      );
  }

  Future<void> notificationSettings() async {
    if (await DailyAlert.openSettings() || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('请在系统设置中找到 AI Assistant 并允许通知')),
    );
  }

  Future<void> flightNotifications(bool value) async {
    setState(() => busy = true);
    try {
      await DailyAlert.setFlightAlerts(value);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is FormatException ? e.message : '通知设置失败，请检查权限'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh();
      }
    }
  }

  Future<void> schedule(bool enable) async {
    final m = minutes ?? 480;
    final time = enable
        ? await showTimePicker(
            context: context,
            initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
          )
        : null;
    if (!mounted || enable && time == null) return;
    setState(() => busy = true);
    try {
      await DailyAlert.set(time == null ? null : time.hour * 60 + time.minute);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is FormatException ? e.message : '通知设置未完成，请检查系统权限'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = upcoming(widget.agenda.entries, today);
    final now = DateTime.now();
    final travel = events
        .where((e) => !e.utc.isBefore(now) && e.date.isBefore(day(today, 8)))
        .toList();
    final due = book?.due(today) ?? [];
    final theme = Theme.of(context);
    final m = minutes;
    final limit = book?.budgets[Book.key(today)];
    Widget heading(String name) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Text(name, style: theme.textTheme.titleMedium),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('消息中心'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: refresh,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              onRefresh: refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                children: [
                  if (loading) const LinearProgressIndicator(),
                  if (DailyAlert.supported)
                    ListTile(
                      leading: const Icon(LucideIcons.bell),
                      title: const Text('每日简报'),
                      subtitle: Text(
                        denied && m != null
                            ? '系统通知权限已关闭'
                            : m == null
                            ? '未开启'
                            : TimeOfDay(
                                hour: m ~/ 60,
                                minute: m % 60,
                              ).format(context),
                      ),
                      onTap: busy ? null : () => schedule(true),
                      trailing: Switch(
                        value: m != null,
                        onChanged: busy ? null : schedule,
                      ),
                    ),
                  if (denied)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: busy ? null : notificationSettings,
                        icon: const Icon(LucideIcons.settings),
                        label: const Text('打开系统通知设置'),
                      ),
                    ),
                  if (failure != null)
                    Text(
                      failure!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (supportsLibrary || widget.morningStore != null)
                    Visibility(
                      maintainState: true,
                      visible: !hidden,
                      child: MorningPanel(
                        store: widget.morningStore,
                        controls: controlled,
                      ),
                    ),
                  if (officeSupported)
                    BriefMeetings(
                      key: meetingKey,
                      agenda: widget.agenda,
                      save: widget.save,
                    ),
                  if (locked)
                    ListTile(
                      leading: const Icon(LucideIcons.lock),
                      title: const Text('解锁查看财务与邮箱'),
                      onTap: () => ledger(''),
                    ),
                  if (notices.isNotEmpty)
                    BriefMail(items: notices, onAction: handleMail),
                  if (pendingTrips > 0)
                    ListTile(
                      leading: const Icon(LucideIcons.ticketsPlane),
                      title: Text('邮件行程 · 待核对 $pendingTrips 项'),
                      onTap: () => ledger('邮箱后台同步'),
                    ),
                  if (mail > 0 || failed > 0)
                    ListTile(
                      leading: const Icon(LucideIcons.mail),
                      title: Text('邮箱账单 · 待核对 $mail 项'),
                      subtitle: failed == 0 ? null : Text('$failed 个邮箱需要检查'),
                      onTap: () => ledger('邮箱后台同步'),
                    ),
                  if (limit != null)
                    controlled(
                      budget(limit, Totals(book!.month(today)).spent),
                      (menu) => ListTile(
                        trailing: menu,
                        leading: const Icon(LucideIcons.wallet),
                        title: Text(
                          '本月预算余额 ¥${yuan(limit - Totals(book!.month(today)).spent)}',
                        ),
                        onTap: () => ledger(''),
                      ),
                    ),
                  if (DailyAlert.supported &&
                      (flightAlerts ||
                          flights.isNotEmpty ||
                          events.any(
                            (e) => e.order.current.kind == LegKind.flight,
                          )))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('航班动态通知'),
                      secondary: const Icon(LucideIcons.bellRing),
                      subtitle: flightAlerts && denied
                          ? const Text('系统通知权限已关闭')
                          : null,
                      value: flightAlerts,
                      onChanged: busy ? null : flightNotifications,
                    ),
                  for (final flight in flights.where(
                    (w) => w.airport!.active(now),
                  ))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        LucideIcons.radar,
                        color: flight.report?.cancelled == true
                            ? theme.colorScheme.error
                            : null,
                      ),
                      title: Text(flight.label),
                      subtitle: Text(
                        [
                          flight.flightSummary(now),
                          if (flight.unread > 0) '${flight.unread} 条新动态',
                          if (flight.failure != null && flight.report != null)
                            flight.failure!,
                        ].join(' · '),
                      ),
                      onTap: () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SourcePage(
                              store: sourcesStore,
                              initial: Topic.flight,
                            ),
                          ),
                        );
                        if (mounted) await refresh();
                      },
                    ),
                  for (final entry in fares.entries)
                    if (entry.value.quietUntil?.isAfter(now) != true)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(LucideIcons.plane),
                        title: Text(entry.value.label),
                        subtitle: Text(
                          [
                            entry.value.fareStatus,
                            if (entry.value.unread > 0)
                              '${entry.value.unread} 条提醒',
                            if (entry.value.failure != null)
                              entry.value.failure!,
                            if (entry.value.success != null)
                              '查询 ${entry.value.success!.toLocal().toString().substring(0, 16)}',
                          ].join(' · '),
                        ),
                        onTap: () async {
                          await Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => SourcePage(
                                store: sourcesStore,
                                initial: Topic.fare,
                              ),
                            ),
                          );
                          if (mounted) await refresh();
                        },
                        trailing: PopupMenuButton<String>(
                          tooltip: '机票操作',
                          enabled: !busy,
                          onSelected: (action) =>
                              handleFare(entry.key, entry.value, action),
                          itemBuilder: (_) => [
                            if (entry.value.quote != null &&
                                entry.value.failure == null)
                              const PopupMenuItem(
                                value: 'ask',
                                child: Text('交给电脑助理评估'),
                              ),
                            const PopupMenuItem(
                              value: 'later',
                              child: Text('一小时后再显示'),
                            ),
                            const PopupMenuItem(
                              value: 'ignore',
                              child: Text('今天忽略'),
                            ),
                          ],
                        ),
                      ),
                  if (unreadNews != 0 || sourceErrors != 0)
                    ListTile(
                      leading: const Icon(LucideIcons.rss),
                      title: Text('动态监测 · $unreadNews 条未读'),
                      subtitle: sourceErrors > 0
                          ? Text('$sourceErrors 个来源检查失败')
                          : null,
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SourcePage(store: sourcesStore),
                          ),
                        );
                        if (mounted) await refresh();
                      },
                    ),
                  if (healthCount != 0)
                    ListTile(
                      leading: const Icon(LucideIcons.heartPulse),
                      title: Text(
                        healthCount < 0
                            ? '健康计划读取失败'
                            : '健康计划 · $healthCount 项待处理',
                      ),
                      onTap: () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => HealthGate(
                              HealthSection.plans,
                              care: healthStore,
                            ),
                          ),
                        );
                        if (mounted) await refresh();
                      },
                    ),
                  if (travel.isNotEmpty) heading('近期行程'),
                  for (final event in travel)
                    TravelEventTile(event: event, store: widget.trips!),
                  if (projects.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      leading: const Icon(LucideIcons.listChecks),
                      title: Text('进行中项目 · ${projects.length}'),
                      children: [
                        for (final p in projects)
                          controlled(
                            reminder(p.record, p.next, progress: p.label),
                            (menu) => ListTile(
                              title: Text(p.record.title),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.label),
                                  const SizedBox(height: 6),
                                  LinearProgressIndicator(
                                    value: p.completed / p.total,
                                  ),
                                ],
                              ),
                              trailing: menu,
                              onTap: busy
                                  ? null
                                  : () => process((
                                      record: p.record,
                                      item: p.next,
                                    )),
                            ),
                          ),
                      ],
                    ),
                  if (records.isNotEmpty) heading('资料提醒'),
                  for (final row in records)
                    if (row.record.reminderOnly)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${row.record.subject.label} · 私密提醒'),
                        subtitle: Text('截止 ${isoDay(row.item.due)}'),
                        leading: Checkbox(
                          value: false,
                          onChanged: busy
                              ? null
                              : (_) => process(row, complete: true),
                        ),
                        trailing: IconButton(
                          tooltip: '明天再提醒',
                          icon: const Icon(LucideIcons.alarmClock),
                          onPressed: busy
                              ? null
                              : () => process(row, complete: false),
                        ),
                        onTap: busy ? null : () => process(row),
                      )
                    else
                      controlled(
                        reminder(row.record, row.item),
                        (menu) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Checkbox(
                            value: false,
                            onChanged: busy
                                ? null
                                : (_) => process(row, complete: true),
                          ),
                          title: Text(row.item.label),
                          subtitle: Text(
                            '${row.record.title} · 截止 ${isoDay(row.item.due)}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '明天再提醒',
                                icon: const Icon(LucideIcons.alarmClock),
                                onPressed: busy
                                    ? null
                                    : () => process(row, complete: false),
                              ),
                              menu,
                            ],
                          ),
                          onTap: busy ? null : () => process(row),
                        ),
                      ),
                  if (!loading &&
                      rows.isEmpty &&
                      due.isEmpty &&
                      records.isEmpty &&
                      travel.isEmpty &&
                      healthCount <= 0)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: Text('暂无到期事项')),
                    ),
                  for (final group in ['逾期', '今天', '未来七天']) ...[
                    if (rows.any((e) => bucket(e.date) == group) ||
                        due.any((p) => bucket(p.date) == group))
                      heading(group),
                    for (final p in due.where((p) => bucket(p.date) == group))
                      controlled(
                        payment(p),
                        (menu) => ListTile(
                          leading: Icon(
                            p.kind == FinanceKind.card
                                ? LucideIcons.creditCard
                                : LucideIcons.repeat,
                          ),
                          title: Text(p.name),
                          subtitle: Text(
                            '${relativeDay(p.date, today)} · ${p.kind.label} ¥${yuan(p.outstanding)}',
                          ),
                          trailing: menu,
                          onTap: () => ledger(p.kind.label),
                        ),
                      ),
                    for (final e in rows.where((e) => bucket(e.date) == group))
                      ListTile(
                        title: Text(e.title),
                        subtitle: Text(relativeDay(e.date, today)),
                        leading: Checkbox(
                          value: false,
                          onChanged: busy ? null : (_) => change(e, e.toggle()),
                        ),
                        trailing: IconButton(
                          tooltip: '延后一天',
                          icon: const Icon(LucideIcons.calendarClock),
                          onPressed: busy
                              ? null
                              : () => change(
                                  e,
                                  e.reschedule(
                                    day(
                                      e.date.isBefore(today) ? today : e.date,
                                      1,
                                    ),
                                  ),
                                ),
                        ),
                        onTap: busy
                            ? null
                            : () async {
                                await widget.edit(e);
                                if (mounted) await refresh();
                              },
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String bucket(DateTime d) => d.isBefore(today)
      ? '逾期'
      : d == today
      ? '今天'
      : '未来七天';
}
