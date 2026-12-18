import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'brief_controls.dart';
import 'commute_alerts.dart';
import 'daily_alert.dart';
import 'itinerary.dart';
import 'mail_sync.dart' show scheduleSources;
import 'hk_traffic.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'morning.dart';
import 'travel_weather.dart';

class MorningPanel extends StatefulWidget {
  const MorningPanel({super.key, this.store, this.client, this.controls});
  final BriefTile? controls;
  final MemoryStore? store;
  final http.Client? client;
  @override
  State<MorningPanel> createState() => _MorningPanelState();
}

class _MorningPanelState extends State<MorningPanel> {
  late final store = widget.store ?? morningStore();
  bool alerts = false;
  late final client = widget.client ?? http.Client();
  Memory? record;
  Morning? morning;
  String? error;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    if (widget.client == null) client.close();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final rows = await store.read();
      if (!mounted) return;
      record = rows.singleOrNull;
      final data = record == null ? null : Morning.decode(record!);
      if (data?.commute != null && DailyAlert.supported) {
        try {
          alerts =
              await SharedPreferencesAsync().getBool(CommuteAlerts.key) == true;
        } catch (_) {
          alerts = false;
        }
      }
      if (!mounted) return;
      setState(() {
        morning = data;
        busy = false;
        error = null;
      });
      if (data != null && data.auto && data.stale(DateTime.now())) {
        await update();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '天气设置读取失败';
        });
      }
    }
  }

  Future<void> persist(Morning? value) async {
    final next = value?.encode(record);
    await store.write(record, next);
    if (mounted) {
      setState(() {
        record = next;
        morning = value;
        error = null;
      });
    }
  }

  Future<void> update() async {
    if (busy || morning == null) return;
    setState(() => busy = true);
    try {
      final current = morning!;
      final forecast = await getForecast(client, current.city);
      if (mounted) await persist(current.withWeather(forecast, DateTime.now()));
    } catch (_) {
      if (mounted) setState(() => error = '天气更新失败，请稍后重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> changeAlerts(bool? value) async {
    if (!DailyAlert.supported) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      alerts = await CommuteAlerts.sync(store, enable: value);
      if (widget.store == null) await scheduleSources();
    } on FormatException catch (e) {
      alerts = false;
      error = e.message;
    } catch (_) {
      error = '出发提醒未完全同步，请重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit() async {
    final result = await Navigator.push<({Morning? data})>(
      context,
      MaterialPageRoute(
        builder: (_) => MorningEditor(initial: morning, client: client),
      ),
    );
    if (!mounted || result == null) return;
    setState(() => busy = true);
    try {
      await persist(result.data);
    } catch (_) {
      if (mounted) setState(() => error = '设置未保存，请重新打开消息中心');
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && alerts) await changeAlerts(null);
    if (mounted && morning?.auto == true && morning!.stale(DateTime.now())) {
      await update();
    }
  }

  Future<void> route(Commute c) async {
    final apple = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('将目的地交给地图'),
        content: Text(c.destination),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apple 地图'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Google 地图'),
          ),
        ],
      ),
    );
    if (apple == null || !mounted) return;
    try {
      if (await launchUrl(
        c.maps(apple),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('地图暂不可用')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = morning;
    final now = DateTime.now();
    Widget panel(Widget? menu) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(LucideIcons.cloudSun),
          title: Text(data == null ? '天气与通勤' : data.city.label),
          subtitle: data == null ? null : Text(data.summary(now)),
          onTap: busy ? null : edit,
          trailing: data == null
              ? const Icon(LucideIcons.plus)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '更新天气',
                      icon: const Icon(LucideIcons.refreshCw),
                      onPressed: busy ? null : update,
                    ),
                    ?menu,
                  ],
                ),
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (data?.commute != null && DailyAlert.supported)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('通勤出发提醒'),
            subtitle: Text(
              data!.commute!.road == null ? '按计划时间提醒' : '含出发前一小时内的路况检查',
            ),
            value: alerts,
            onChanged: busy ? null : changeAlerts,
          ),
        if (data?.city.code == 'HK' || data?.city.zone == 'Asia/Hong_Kong')
          TrafficPanel(client: client, morning: data),
        if (data?.commute case final c?)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(LucideIcons.navigation),
              label: const Text('查看通勤路线'),
              onPressed: () => route(c),
            ),
          ),
      ],
    );
    final controls = widget.controls;
    final revision = record?.revision;
    if (controls == null ||
        data == null ||
        revision == null ||
        busy ||
        error != null) {
      return panel(null);
    }
    return controls(
      BriefItem(
        '天气与通勤',
        revision,
        '请根据以下当地预报和通勤设置提供出行建议，注明缺失或过期信息。\n'
            '${data.city.label} · ${data.city.zone}\n${data.summary(now)}',
        () async => (await store.read()).singleOrNull?.revision == revision,
      ),
      panel,
    );
  }
}

class TrafficPanel extends StatefulWidget {
  const TrafficPanel({super.key, required this.client, this.morning});
  final Morning? morning;
  final http.Client client;
  @override
  State<TrafficPanel> createState() => _TrafficPanelState();
}

class _TrafficPanelState extends State<TrafficPanel> {
  List<RoadTime> rows = [];
  bool busy = false, failed = false;
  Timer? timer;
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void expire() {
    timer?.cancel();
    if (!mounted) return;
    final now = DateTime.now();
    setState(() {
      rows = rows.where((r) => r.fresh(now)).toList();
      if (rows.isEmpty) failed = true;
    });
    if (rows.isNotEmpty) {
      final first = rows
          .map((r) => r.captured)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      timer = Timer(
        first.add(const Duration(minutes: 10)).difference(now),
        expire,
      );
    }
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final times = await fetchTraffic(widget.client);
      if (!mounted) return;
      rows = times;
      failed = false;
    } catch (_) {
      failed = true;
    } finally {
      busy = false;
      expire();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        icon: Icon(rows.isEmpty ? LucideIcons.car : LucideIcons.refreshCw),
        onPressed: busy ? null : refresh,
        label: Text(rows.isEmpty ? '查看香港路况' : '刷新香港路况'),
      ),
      if (busy) const LinearProgressIndicator(),
      if (failed) const Text('路况更新失败或已过期'),
      if (rows.isNotEmpty) const Text('香港运输署 · 路段行车时间'),
      if (widget.morning?.commute?.adjustment(
            widget.morning!.city,
            DateTime.now(),
            rows,
          )
          case final shift?)
        Text('建议提前 ${shift.extra} 分钟 · ${localStamp(shift.leave)} 出发'),
      for (final r in rows)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(r.route),
          subtitle: Text('约 ${r.minutes} 分钟 · ${r.hongKongTime} 香港时间'),
        ),
    ],
  );
}

class MorningEditor extends StatefulWidget {
  const MorningEditor({super.key, required this.initial, required this.client});
  final Morning? initial;
  final http.Client client;
  @override
  State<MorningEditor> createState() => _MorningEditorState();
}

class _MorningEditorState extends State<MorningEditor> {
  late final old = widget.initial;
  late City? city = old?.city;
  late bool auto = old?.auto ?? false, enabled = old?.commute != null;
  late int arrival = old?.commute?.arrival ?? 540;
  late final days = {
    ...?old?.commute?.days,
    if (old?.commute == null) ...[1, 2, 3, 4, 5],
  };
  late String destination = old?.commute?.destination ?? '';
  late (String, String)? road = old?.commute?.road;
  late String usual = old?.commute?.usual?.toString() ?? '';
  late String minutes = (old?.commute?.minutes ?? 30).toString(),
      buffer = (old?.commute?.buffer ?? 10).toString();
  String query = '';
  List<City> options = [];
  String? error;
  bool busy = false;
  Future<void> search() async {
    if (busy) return;
    setState(() {
      busy = true;
      options = [];
      error = null;
    });
    try {
      final found = await findCities(widget.client, query);
      if (mounted) {
        setState(() {
          options = found;
          if (found.isEmpty) error = '未找到城市';
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '查找失败，请核对城市或网络');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void save() {
    try {
      if (city == null || query.isNotEmpty) {
        throw const FormatException('请先选定城市');
      }
      final selected = city!.zone == 'Asia/Hong_Kong' ? road : null;
      final c = enabled
          ? Commute(
              destination.trim(),
              arrival,
              int.tryParse(minutes) ?? -1,
              int.tryParse(buffer) ?? -1,
              days,
              road: selected,
              usual: selected == null ? null : int.tryParse(usual),
            )
          : null;
      final same = city == old?.city;
      final data = Morning(
        city!,
        commute: c,
        auto: auto,
        weather: same ? old!.weather : [],
        updated: same ? old!.updated : null,
      );
      Navigator.pop(context, (data: data));
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除城市、天气和通勤设置？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) Navigator.pop(context, (data: null));
  }

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay(hour: arrival ~/ 60, minute: arrival % 60);
    return Scaffold(
      appBar: AppBar(
        title: const Text('天气与通勤'),
        actions: [
          if (old != null)
            IconButton(
              icon: const Icon(LucideIcons.trash2),
              tooltip: '清除天气与通勤',
              onPressed: busy ? null : remove,
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(18, 6, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.check),
              label: const Text('保存设置'),
              onPressed: busy ? null : save,
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
              children: [
                TextField(
                  key: ValueKey(city),
                  decoration: InputDecoration(
                    labelText: '搜索城市 · Open-Meteo',
                    suffixIcon: IconButton(
                      tooltip: '查找城市',
                      icon: const Icon(LucideIcons.search),
                      onPressed: busy ? null : search,
                    ),
                  ),
                  enabled: !busy,
                  onChanged: (v) => setState(() {
                    query = v.trim();
                    options = [];
                  }),
                  onSubmitted: (_) => search(),
                ),
                if (busy) const LinearProgressIndicator(),
                for (final candidate in options)
                  ListTile(
                    title: Text(candidate.label),
                    subtitle: Text(candidate.zone),
                    onTap: () => setState(() {
                      city = candidate;
                      road = null;
                      usual = '';
                      options = [];
                      query = '';
                      error = null;
                    }),
                  ),
                if (city != null)
                  ListTile(
                    leading: const Icon(LucideIcons.mapPin),
                    title: Text(city!.label),
                    subtitle: Text(city!.zone),
                  ),
                SwitchListTile(
                  title: const Text('打开简报时更新天气'),
                  value: auto,
                  onChanged: (v) => setState(() => auto = v),
                ),
                SwitchListTile(
                  title: const Text('通勤计划'),
                  value: enabled,
                  onChanged: (v) => setState(() => enabled = v),
                ),
                if (enabled) ...[
                  TextFormField(
                    initialValue: destination,
                    decoration: const InputDecoration(labelText: '目的地'),
                    maxLength: 160,
                    onChanged: (v) => destination = v,
                  ),
                  ListTile(
                    title: const Text('当地到达时间'),
                    trailing: Text(time.format(context)),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: time,
                      );
                      if (mounted && picked != null) {
                        setState(
                          () => arrival = picked.hour * 60 + picked.minute,
                        );
                      }
                    },
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: minutes,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '路程（分）'),
                          onChanged: (v) => minutes = v,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          initialValue: buffer,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '预留（分）'),
                          onChanged: (v) => buffer = v,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (city?.zone == 'Asia/Hong_Kong') ...[
                    DropdownButtonFormField<(String, String)>(
                      isExpanded: true,
                      initialValue: road,
                      itemHeight: null,
                      decoration: const InputDecoration(labelText: '通勤路段'),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('不关联路况'),
                        ),
                        for (final r in trafficRoutes.entries)
                          DropdownMenuItem(value: r.key, child: Text(r.value)),
                      ],
                      onChanged: (v) => setState(() => road = v),
                    ),
                    if (road != null)
                      TextFormField(
                        initialValue: usual,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '全程中该路段平时耗时（分）',
                        ),
                        onChanged: (v) => usual = v,
                      ),
                  ],
                  Wrap(
                    spacing: 6,
                    children: [
                      for (var d = 1; d <= 7; d++)
                        FilterChip(
                          label: Text('周${"一二三四五六日"[d - 1]}'),
                          selected: days.contains(d),
                          onSelected: (v) => setState(() {
                            if (v) {
                              days.add(d);
                            } else {
                              days.remove(d);
                            }
                          }),
                        ),
                    ],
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
