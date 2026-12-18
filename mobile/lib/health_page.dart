import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:health/health.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'care_page.dart';
import 'medical_history.dart';
import 'lab_page.dart';

enum Metric {
  steps('步数', '步', [HealthDataType.STEPS]),
  sleep('睡眠', '分钟', [
    HealthDataType.SLEEP_ASLEEP,
    HealthDataType.SLEEP_LIGHT,
    HealthDataType.SLEEP_DEEP,
    HealthDataType.SLEEP_REM,
  ]),
  workout('运动', '分钟', [HealthDataType.WORKOUT]),
  weight('体重', 'kg', [HealthDataType.WEIGHT]);

  const Metric(this.label, this.unit, this.types);
  final String label, unit;
  final List<HealthDataType> types;
}

typedef Sample = ({
  String id,
  String source,
  DateTime from,
  DateTime to,
  double value,
});
typedef DailyValue = ({DateTime date, double amount, Set<String> sources});

List<DailyValue> trends(Metric metric, Iterable<Sample> samples, DateTime now) {
  final ids = <Object>{};
  final unique =
      samples
          .where(
            (s) =>
                s.value.isFinite &&
                s.value >= 0 &&
                ids.add(
                  s.id.isEmpty
                      ? (s.source, s.from, s.to, s.value)
                      : (s.source, s.id, s.from, s.to),
                ),
          )
          .toList()
        ..sort((a, b) => a.from.compareTo(b.from));
  final result = <DailyValue>[];
  for (var i = 0; i < 7; i++) {
    final start = day(now, -i), end = i == 0 ? now : day(now, 1 - i);
    final sources = <String>{};
    double amount = 0;
    var cursor = start;
    for (final s in unique) {
      if (!s.from.isBefore(end)) break;
      if (metric == Metric.sleep || metric == Metric.workout) {
        if (!s.to.isAfter(start) || !s.to.isAfter(s.from)) continue;
        final left = s.from.isAfter(cursor) ? s.from : cursor;
        final right = s.to.isBefore(end) ? s.to : end;
        if (!right.isAfter(left)) continue;
        amount += right.difference(left).inSeconds / 60;
        cursor = right;
      } else {
        if (s.from.isBefore(start)) continue;
        if (metric == Metric.weight) {
          sources.clear();
          amount = s.value;
        } else {
          amount += s.value;
        }
      }
      sources.add(s.source);
    }
    if (sources.isNotEmpty) {
      result.add((date: start, amount: amount, sources: sources));
    }
  }
  return result;
}

abstract interface class HealthReader {
  Future<List<DailyValue>> read(
    Metric metric,
    DateTime now,
    bool Function() active,
  );
}

class SystemHealth implements HealthReader {
  final health = Health();
  @override
  Future<List<DailyValue>> read(
    Metric metric,
    DateTime now,
    bool Function() active,
  ) async {
    await health.configure();
    final android = defaultTargetPlatform == TargetPlatform.android;
    if (android &&
        await health.getHealthConnectSdkStatus() !=
            HealthConnectSdkStatus.sdkAvailable) {
      throw const FormatException('设备尚未启用 Health Connect');
    }
    final types = metric.types;
    final modes = List.filled(types.length, HealthDataAccess.READ);
    Future<bool> granted() async =>
        !android ||
        await health.hasPermissions(types, permissions: modes) == true;
    if (!active()) return [];
    final ok = await health.requestAuthorization(types, permissions: modes);
    if (!active() || !ok || !await granted()) {
      throw const FormatException('未获得读取权限');
    }
    final points = <Sample>[];
    if (metric == Metric.steps) {
      for (var i = 0; i < 7; i++) {
        if (!active() || !await granted()) return [];
        final from = day(now, -i), to = i == 0 ? now : day(now, 1 - i);
        if (!from.isBefore(to)) continue;
        final count = await health.getTotalStepsInInterval(from, to);
        if (count > 0) {
          points.add((
            id: isoDay(from),
            source: android ? 'Health Connect' : 'Apple 健康',
            from: from,
            to: to,
            value: count.toDouble(),
          ));
        }
      }
    } else {
      if (!active()) return [];
      final rows = await health.getHealthDataFromTypes(
        types: types,
        startTime: day(now, -7),
        endTime: now,
      );
      for (final p in rows) {
        final v = p.value;
        if (metric == Metric.weight && v is! NumericHealthValue) continue;
        points.add((
          id: p.uuid,
          source: p.sourceName.isEmpty ? p.sourceId : p.sourceName,
          from: p.dateFrom.toLocal(),
          to: p.dateTo.toLocal(),
          value: v is NumericHealthValue ? v.numericValue.toDouble() : 0.0,
        ));
      }
    }
    return active() && await granted() ? trends(metric, points, now) : [];
  }
}

class HealthPage extends StatefulWidget {
  const HealthPage({super.key, this.reader});
  final HealthReader? reader;
  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> with WidgetsBindingObserver {
  late final reader = widget.reader ?? SystemHealth();
  int generation = 0;
  bool busy = false;
  Metric? selected;
  List<DailyValue> results = [];
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void clear() {
    setState(() {
      generation++;
      results = [];
      busy = false;
      selected = null;
      error = null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      clear();
    }
  }

  Future<void> read(Metric metric) async {
    final id = ++generation;
    bool active() => mounted && generation == id;
    setState(() {
      busy = true;
      selected = metric;
      error = null;
      results = [];
    });
    try {
      final data = await reader.read(metric, DateTime.now(), active);
      if (active()) setState(() => results = data);
    } catch (e) {
      if (active()) {
        setState(
          () => error = e is FormatException ? e.message : '读取失败，请检查系统健康权限',
        );
      }
    } finally {
      if (active()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final peak = results.fold<double>(1, (v, r) => v > r.amount ? v : r.amount);
    return Scaffold(
      appBar: AppBar(
        title: const Text('健康趋势'),
        actions: [
          if (selected != null)
            IconButton(
              icon: const Icon(LucideIcons.x),
              tooltip: '清除本次读取',
              onPressed: clear,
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
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.calendarHeart),
                  title: const Text('健康计划与记录'),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: busy
                      ? null
                      : () {
                          clear();
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(builder: (_) => const CarePage()),
                          );
                        },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.fileHeart),
                  title: const Text('体检报告'),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: busy
                      ? null
                      : () {
                          clear();
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(builder: (_) => const LabPage()),
                          );
                        },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.users),
                  title: const Text('家庭健康档案'),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: busy
                      ? null
                      : () {
                          clear();
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const MedicalHistory(),
                            ),
                          );
                        },
                ),
                for (final m in Metric.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.label),
                    selected: selected == m,
                    leading: Icon(switch (m) {
                      Metric.steps => LucideIcons.footprints,
                      Metric.sleep => LucideIcons.moon,
                      Metric.workout => LucideIcons.dumbbell,
                      Metric.weight => LucideIcons.scale,
                    }),
                    trailing: const Icon(LucideIcons.refreshCw, size: 18),
                    onTap: busy ? null : () => read(m),
                  ),
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (selected != null && !busy && error == null) ...[
                  const Divider(height: 24),
                  Text(
                    '近七天 · ${selected!.label}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (results.isEmpty) const Text('暂无可读取数据'),
                  for (final r in results)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${isoDay(r.date)} · ${r.amount.toStringAsFixed(selected == Metric.weight ? 1 : 0)} ${selected!.unit}',
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(value: r.amount / peak),
                          Text(r.sources.join(' · ')),
                        ],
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
