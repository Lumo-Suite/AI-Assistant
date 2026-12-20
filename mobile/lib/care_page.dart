import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'care.dart';
import 'care_alerts.dart';
import 'daily_alert.dart';
import 'memory_store.dart';
import 'planner.dart';

class CarePage extends StatefulWidget {
  const CarePage({super.key, this.store, this.alertStore, this.member});
  final MemoryStore? store;
  final MemoryStore? alertStore;
  final String? member;
  @override
  State<CarePage> createState() => _CarePageState();
}

class _CarePageState extends State<CarePage> {
  late final store = widget.store ?? careStore();
  List<Care> rows = [];
  String? owner, error;
  bool busy = true;
  CareAlertStatus alerts = (enabled: false, scheduled: 0, pending: 0);
  String? notificationError;
  Future<void> refreshAlerts([bool? enable]) async {
    if (!DailyAlert.supported) return;
    if (enable != null && mounted) setState(() => busy = true);
    try {
      final next = await CareAlerts.sync(
        widget.alertStore ?? store,
        enable: enable,
      );
      if (mounted) {
        setState(() {
          alerts = next;
          notificationError = null;
        });
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          alerts = (enabled: false, scheduled: 0, pending: 0);
          notificationError = e.message;
        });
      }
    } catch (_) {
      if (mounted) setState(() => notificationError = '通知未能同步，请下拉重试');
    } finally {
      if (enable != null && mounted) setState(() => busy = false);
    }
  }

  late final Timer timer;
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        if (!busy) unawaited(refreshAlerts());
      },
    );
    timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
    load();
  }

  @override
  void dispose() {
    timer.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final values = (await store.read()).map(Care.decode).toList();
      await refreshAlerts();
      if (mounted) {
        setState(() {
          rows = values;
          if (!rows.any((v) => v.owner == owner)) owner = null;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '健康计划读取失败');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> write(Care? old, Care? next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await store.write(old?.original, next?.record());
      await load();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is FormatException ? e.message : '保存失败，请刷新记录';
        });
      }
    }
  }

  Future<void> remove(Care row) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除记录和完成历史？'),
        content: Text(row.title),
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
    if (ok == true && mounted) await write(row, null);
  }

  Future<void> create() async {
    final value = await Navigator.push<Care>(
      context,
      MaterialPageRoute(
        builder: (_) => CareForm(
          owner: widget.member ?? owner ?? '本人',
          fixed: widget.member != null,
        ),
      ),
    );
    if (value != null && mounted) {
      await write(null, value);
      if (mounted && error == null) setState(() => owner = value.owner);
    }
  }

  String stamp(DateTime date) => date.toString().substring(0, 16);
  Future<void> recordCompletion(Care row, {bool earlier = false}) async {
    DateTime? actual;
    if (earlier) {
      final due = row.next!;
      final now = DateTime.now();
      if (!row.due(now)) return;
      final date = await showDatePicker(
        context: context,
        initialDate: due,
        firstDate: due,
        lastDate: now,
        helpText: '实际完成日期',
      );
      if (date == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(due),
        helpText: '实际完成时间',
      );
      if (time == null || !mounted) return;
      actual = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      if (actual.hour != time.hour || actual.minute != time.minute) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('该时刻在设备时区不存在，请重新选择')));
        return;
      }
    }
    try {
      await write(row, row.complete(DateTime.now(), actual: actual));
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final list = rows.where((r) => owner == null || owner == r.owner).toList()
      ..sort((a, b) {
        if (a.due(now) != b.due(now)) return a.due(now) ? -1 : 1;
        if (a.next == null && b.next == null) return b.start.compareTo(a.start);
        if (a.next == null) return 1;
        if (b.next == null) return -1;
        return a.next!.compareTo(b.next!);
      });
    final today = list.where((r) => day(r.start) == day(now));
    final kcal = today.fold<double>(
      0,
      (sum, r) => sum + (r.meal?.calories ?? 0),
    );
    final total = list.fold<int>(0, (sum, r) => sum + (r.cents ?? 0));
    return Scaffold(
      appBar: AppBar(
        title: const Text('健康计划与记录'),
        actions: [
          IconButton(
            tooltip: '新增健康记录',
            icon: const Icon(LucideIcons.plus),
            onPressed: busy ? null : create,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (busy) const LinearProgressIndicator(),
                  if (DailyAlert.supported)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('计划系统通知'),
                      subtitle: Text(
                        notificationError ??
                            (alerts.enabled
                                ? '已安排 ${alerts.scheduled} 个时刻${alerts.pending > 0 ? " · 另有 ${alerts.pending} 个待安排" : ""}'
                                : '所有成员 · 锁屏隐藏详情'),
                      ),
                      value: alerts.enabled,
                      onChanged: busy ? null : refreshAlerts,
                    ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (widget.member != null)
                    Text(
                      widget.member!,
                      style: Theme.of(context).textTheme.titleMedium,
                    )
                  else if (rows.isNotEmpty)
                    DropdownButton<String>(
                      isExpanded: true,
                      value: owner ?? '',
                      items: [
                        const DropdownMenuItem(value: '', child: Text('全部成员')),
                        for (final name in rows.map((r) => r.owner).toSet())
                          DropdownMenuItem(value: name, child: Text(name)),
                      ],
                      onChanged: (v) =>
                          setState(() => owner = v == '' ? null : v),
                    ),
                  if (kcal > 0) Text('今日估算 · ${kcal.toStringAsFixed(1)} kcal'),
                  if (total > 0) Text('累计医疗费用 · ¥${yuan(total)}'),
                  if (!busy && list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('暂无健康记录')),
                    ),
                  for (final r in list)
                    ExpansionTile(
                      key: ValueKey(r.original!.revision),
                      tilePadding: EdgeInsets.zero,
                      title: Text('${r.title} · ${r.owner}'),
                      subtitle: Text(
                        [
                          r.kind.label,
                          if (r.additionalMinutes.isNotEmpty)
                            '每日 · ${r.dailyMinutes.map((m) => TimeOfDay(hour: m ~/ 60, minute: m % 60).format(context)).join("、")}',
                          if (r.week case final w?) ...[
                            '每周 ${w.minutes} 分钟 · ${w.summary}',
                            if (!r.paused && r.next != null)
                              '本次 ${w.duration(r.next!.weekday)} 分钟',
                          ],
                          if (r.paused)
                            '已暂停'
                          else if (r.next != null)
                            '${r.due(now) ? "已到期" : "下次"} ${stamp(r.next!)}'
                          else if (r.times.isNotEmpty)
                            '已完成 · ${stamp(r.times.last)}'
                          else
                            stamp(r.start),
                          if (r.meal != null) r.meal!.summary,
                          if (r.cents != null) '¥${yuan(r.cents!)}',
                        ].join('\n'),
                      ),
                      children: [
                        for (final t in r.times.reversed)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('完成于 ${stamp(t)}'),
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (r.due(now)) ...[
                              FilledButton.icon(
                                onPressed: busy
                                    ? null
                                    : () => recordCompletion(r),
                                icon: const Icon(LucideIcons.check),
                                label: const Text('记录完成'),
                              ),
                              TextButton.icon(
                                onPressed: busy
                                    ? null
                                    : () => recordCompletion(r, earlier: true),
                                icon: const Icon(LucideIcons.history),
                                label: const Text('补录时间'),
                              ),
                            ],
                            if (r.next != null)
                              IconButton(
                                icon: Icon(
                                  r.paused
                                      ? LucideIcons.play
                                      : LucideIcons.pause,
                                ),
                                tooltip: r.paused ? '恢复计划' : '暂停计划',
                                onPressed: busy
                                    ? null
                                    : () =>
                                          write(r, r.change(paused: !r.paused)),
                              ),
                            if (r.times.isNotEmpty)
                              IconButton(
                                icon: const Icon(LucideIcons.undo2),
                                tooltip: '撤销最近完成',
                                onPressed: busy
                                    ? null
                                    : () => write(
                                        r,
                                        r.change(
                                          times: r.times.sublist(
                                            0,
                                            r.times.length - 1,
                                          ),
                                        ),
                                      ),
                              ),
                            IconButton(
                              icon: const Icon(LucideIcons.trash2),
                              tooltip: '删除记录',
                              onPressed: busy ? null : () => remove(r),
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
}

class CareForm extends StatefulWidget {
  const CareForm({super.key, required this.owner, this.fixed = false});
  final String owner;
  final bool fixed;
  @override
  State<CareForm> createState() => _CareFormState();
}

class _CareFormState extends State<CareForm> {
  late String owner = widget.owner;
  String title = '', cost = '';
  final grams = ['', '', '', ''];
  int interval = 0;
  final extra = <int>{};
  int get primaryMinute => time.hour * 60 + time.minute;
  bool get multiple => kind.supportsMultiple && interval == 1;
  Future<void> pickTime({bool add = false}) async {
    final chosen = await showTimePicker(context: context, initialTime: time);
    if (!mounted || chosen == null) return;
    final minute = chosen.hour * 60 + chosen.minute;
    setState(() {
      if (extra.contains(minute) || (add && minute == primaryMinute)) {
        error = '该时刻已存在';
        return;
      }
      error = null;
      if (add) {
        extra.add(minute);
      } else {
        time = chosen;
      }
    });
  }

  bool customWeek = false;
  final weekdays = <int>{};
  String weeklyMinutes = '';
  ExerciseWeek? get exerciseWeek => kind == CareKind.exercise && customWeek
      ? ExerciseWeek(int.tryParse(weeklyMinutes) ?? 0, weekdays)
      : null;
  Widget weekPreview() {
    try {
      final plan = exerciseWeek!;
      return Text(
        '${plan.summary}\n首次 · ${isoDay(plan.onOrAfter(date, date))}',
      );
    } on FormatException catch (e) {
      return Text(e.message);
    }
  }

  CareKind kind = CareKind.exercise;
  var date = DateTime.now();
  var time = TimeOfDay.now();
  String? error;
  void save() {
    try {
      double value(int i) => double.tryParse(grams[i]) ?? double.nan;
      final minutes = [primaryMinute, if (multiple) ...extra]..sort();
      final r = Care(
        kind,
        title.trim(),
        owner.trim(),
        DateTime(
          date.year,
          date.month,
          date.day,
          minutes.first ~/ 60,
          minutes.first % 60,
        ),
        additionalMinutes: minutes.skip(1),
        interval: kind.scheduled && exerciseWeek == null ? interval : 0,
        week: exerciseWeek,
        meal: kind == CareKind.meal
            ? Meal(value(0), value(1), value(2), value(3))
            : null,
        cents: kind == CareKind.expense ? parseCents(cost) : null,
      );
      Navigator.pop(context, r);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget field(
    String label,
    String initial,
    ValueChanged<String> change, {
    bool numeric = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      key: ValueKey(label),
      initialValue: initial,
      onChanged: change,
      maxLength: 100,
      decoration: InputDecoration(labelText: label, counterText: ''),
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('新增健康记录')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
            children: [
              DropdownButtonFormField<CareKind>(
                initialValue: kind,
                items: [
                  for (final k in CareKind.values)
                    DropdownMenuItem(value: k, child: Text(k.label)),
                ],
                onChanged: (v) => setState(() {
                  if (v != kind) extra.clear();
                  kind = v!;
                  error = null;
                }),
              ),
              if (widget.fixed)
                Text('成员 · $owner')
              else
                field('成员', owner, (s) => owner = s),
              field('内容与目标', title, (s) => title = s),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isoDay(date)),
                trailing: const Icon(LucideIcons.calendarDays),
                onTap: () async {
                  final d = await chooseDay(context, date);
                  if (d != null && mounted) setState(() => date = d);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(time.format(context)),
                trailing: const Icon(LucideIcons.clock),
                onTap: () => pickTime(),
              ),
              if (kind == CareKind.exercise)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('按训练日分配运动时长'),
                  value: customWeek,
                  onChanged: (v) => setState(() {
                    customWeek = v;
                    error = null;
                  }),
                ),
              if (kind == CareKind.exercise && customWeek) ...[
                field(
                  '每周总分钟数',
                  weeklyMinutes,
                  (s) => setState(() => weeklyMinutes = s),
                  numeric: true,
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (var d = 1; d <= 7; d++)
                      FilterChip(
                        label: Text('周${"一二三四五六日"[d - 1]}'),
                        selected: weekdays.contains(d),
                        onSelected: (v) => setState(() {
                          if (v) {
                            weekdays.add(d);
                          } else {
                            weekdays.remove(d);
                          }
                          error = null;
                        }),
                      ),
                  ],
                ),
                weekPreview(),
              ] else if (kind.scheduled)
                DropdownButtonFormField<int>(
                  initialValue: interval,
                  items: [
                    for (final e in const {
                      0: '单次',
                      1: '每日',
                      7: '每周',
                      14: '每两周',
                      28: '每四周',
                    }.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() {
                    interval = v!;
                    if (interval != 1) extra.clear();
                    error = null;
                  }),
                ),
              if (multiple) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final m in (extra.toList()..sort()))
                      InputChip(
                        label: Text(
                          TimeOfDay(
                            hour: m ~/ 60,
                            minute: m % 60,
                          ).format(context),
                        ),
                        onDeleted: () => setState(() {
                          extra.remove(m);
                          error = null;
                        }),
                      ),
                    if (extra.length < 11)
                      TextButton.icon(
                        onPressed: () => pickTime(add: true),
                        icon: const Icon(LucideIcons.clockPlus),
                        label: const Text('添加提醒时刻'),
                      ),
                  ],
                ),
                if (kind == CareKind.medicine)
                  const Text('用药安排请遵医嘱。系统通知可能延迟，请勿依赖它作为唯一提醒。'),
              ],
              if (kind == CareKind.meal)
                for (final (i, label) in [
                  '食用重量（克）',
                  '每百克蛋白质（克）',
                  '每百克脂肪（克）',
                  '每百克碳水（克）',
                ].indexed)
                  field(label, grams[i], (s) => grams[i] = s, numeric: true),
              if (kind == CareKind.expense)
                field('医疗费用（元）', cost, (s) => cost = s, numeric: true),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(LucideIcons.check),
                label: const Text('保存'),
                onPressed: save,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
