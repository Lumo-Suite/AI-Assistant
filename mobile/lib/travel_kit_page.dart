import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'border_guide.dart';
import 'itinerary.dart';
import 'memory_store.dart';
import 'planner.dart';
import 'travel_kit.dart';
import 'travel_weather.dart';
import 'travel_translate.dart';

class TravelKitPage extends StatefulWidget {
  const TravelKitPage({
    super.key,
    required this.order,
    required this.store,
    this.client,
  });
  final Reservation order;
  final MemoryStore store;
  final http.Client? client;
  @override
  State<TravelKitPage> createState() => _TravelKitPageState();
}

class _TravelKitPageState extends State<TravelKitPage> {
  late final client = widget.client ?? http.Client();
  final query = TextEditingController();
  final notes = TextEditingController();
  List<City> results = [];
  TravelKit? draft;
  bool busy = false;
  bool modified = false;
  bool saving = false;
  String? error;
  String? borderCountry;
  bool bordersOpen = false;
  Widget borders(TravelKit kit) {
    final saved = borderSources.keys
        .where(
          (code) => borderSources[code]!.values.any(kit.guides.containsKey),
        )
        .toList();
    final selected =
        borderCountry ?? borderRegion(kit.city?.code) ?? saved.firstOrNull;
    return ExpansionTile(
      initiallyExpanded: bordersOpen,
      onExpansionChanged: (value) => bordersOpen = value,
      tilePadding: EdgeInsets.zero,
      leading: const Icon(LucideIcons.bookOpenCheck),
      title: const Text('入境与过境查验'),
      subtitle: Text('官方摘录 ${kit.guides.length} 份'),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (saved.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              for (final code in saved)
                ChoiceChip(
                  avatar: const Icon(LucideIcons.bookMarked, size: 16),
                  label: Text(countries[code]!),
                  selected: code == selected,
                  showCheckmark: false,
                  onSelected: busy
                      ? null
                      : (_) => setState(() => borderCountry = code),
                ),
            ],
          ),
        DropdownButtonFormField<String>(
          key: ValueKey(selected),
          decoration: const InputDecoration(labelText: '目的地或转机地'),
          initialValue: selected,
          items: [
            for (final e in countries.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: busy ? null : (v) => setState(() => borderCountry = v),
        ),
        for (final e
            in borderSources[selected]?.entries ??
                const <MapEntry<String, String>>[]) ...[
          external(e.key, e.value),
          TextButton.icon(
            icon: const Icon(LucideIcons.download),
            label: Text(kit.guides.containsKey(e.value) ? '刷新官方摘录' : '读取官方摘录'),
            onPressed: busy
                ? null
                : () => run(() async {
                    final guide = await fetchBorder(
                      client,
                      e.value,
                    ).timeout(const Duration(seconds: 18));
                    kit.guides[e.value] =
                        kit.guides[e.value]?.refreshed(guide) ?? guide;
                    modified = true;
                  }),
          ),
          if (kit.guides[e.value] case final guide?) ...[
            if (DateTime.now().difference(guide.checked) >=
                const Duration(days: 7))
              const Text('距上次查验已满 7 天，出发前请复核'),
            Text(
              '官网更新时间 · ${guide.updated ?? "未标注"}\n查验 · ${localStamp(guide.checked)}',
            ),
            SelectableText(guide.url),
            Wrap(
              children: [
                TextButton.icon(
                  icon: const Icon(LucideIcons.languages),
                  label: Text(guide.chinese == null ? '整份译为中文' : '重新翻译'),
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          final lines = await translateGuide(guide.paragraphs);
                          kit.guides[e.value] = guide.translated(lines);
                          modified = true;
                        }),
                ),
                if (guide.chinese != null)
                  IconButton(
                    tooltip: '移除中文译文',
                    icon: const Icon(LucideIcons.eraser),
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            kit.guides[e.value] = guide.translated(null);
                            modified = true;
                          }),
                  ),
                IconButton(
                  tooltip: '移除官方摘录',
                  icon: const Icon(LucideIcons.trash2),
                  onPressed: busy ? null : () => removeGuide(kit, e.key, guide),
                ),
              ],
            ),
            if (guide.chinese != null) const Text('机器翻译仅供参考，入境要求以官方原文为准'),
            for (final (i, line) in guide.paragraphs.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(guide.chinese?[i] ?? line),
                subtitle: guide.chinese == null ? null : Text(line),
                trailing: IconButton(
                  tooltip: '翻译摘录',
                  icon: const Icon(LucideIcons.languages),
                  onPressed: busy
                      ? null
                      : () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => TravelTranslate(initial: line),
                          ),
                        ),
                ),
              ),
          ],
        ],
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    query.dispose();
    notes.dispose();
    if (widget.client == null) client.close();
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
    } catch (e) {
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '操作失败，请检查网络或设备存储';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => run(() async {
    draft = TravelKit.decode(widget.order);
    notes.text = draft!.notes;
  });
  Future<void> removeGuide(
    TravelKit kit,
    String name,
    BorderGuide guide,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除摘录和译文？'),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() {
        kit.guides.remove(guide.url);
        modified = true;
      });
    }
  }

  Future<void> save(TravelKit kit) => run(() async {
    saving = true;
    try {
      final next = kit.save(widget.order);
      await widget.store.write(widget.order.record, next);
      if (mounted) Navigator.pop(context);
    } finally {
      saving = false;
    }
  });

  Future<void> leave(TravelKit kit) async {
    if (saving) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('离线资料尚未保存'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text('放弃修改'),
          ),
          if (!busy && kit.revision == widget.order.history.length)
            FilledButton.icon(
              icon: const Icon(LucideIcons.save),
              onPressed: () => Navigator.pop(ctx, 'save'),
              label: const Text('保存并返回'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') await save(kit);
    if (choice == 'discard' && mounted) Navigator.pop(context);
  }

  Future<void> translate(TravelKit kit) async {
    final text = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => TravelTranslate(country: kit.city?.code, attach: true),
      ),
    );
    if (text == null || !mounted) return;
    final next = [kit.notes, text].where((s) => s.isNotEmpty).join('\n');
    if (next.length > 5000) {
      setState(() => error = '离线备注超过 5000 字，请先精简');
      return;
    }
    setState(() {
      notes.text = kit.notes = next;
      modified = true;
      error = null;
    });
  }

  Future<void> search() => run(() async {
    results = [];
    results = await findCities(client, query.text);
    if (results.isEmpty) error = '未找到城市，请核对名称';
  });
  Future<void> fetch(TravelKit kit) => run(() async {
    kit.weather = await getForecast(client, kit.city!);
    kit.fetched = DateTime.now();
    modified = true;
  });
  Future<void> date(TravelKit kit, bool start) async {
    final value = await chooseDay(context, start ? kit.start : kit.end);
    if (value == null || !mounted) return;
    setState(() {
      error = null;
      if (start) {
        kit.setStart(value);
        modified = true;
      } else if (value.isBefore(kit.start)) {
        error = '结束日不能早于起始日';
      } else {
        kit.end = value;
        modified = true;
      }
    });
  }

  Widget external(String label, String url) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: const Icon(LucideIcons.externalLink, size: 18),
    onTap: busy
        ? null
        : () => run(() async {
            if (!await launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            )) {
              throw const FormatException('无法打开来源');
            }
          }),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !modified && !saving,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && draft != null) leave(draft!);
    },
    child: page(context),
  );
  Widget page(BuildContext context) {
    final kit = draft;
    final city = kit?.city;
    final order = widget.order;
    final changed = kit != null && kit.revision != order.history.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('出行准备'),
        actions: [
          if (kit != null)
            IconButton(
              icon: const Icon(LucideIcons.languages),
              tooltip: '旅行翻译',
              onPressed: busy ? null : () => translate(kit),
            ),
          if (kit != null)
            IconButton(
              icon: const Icon(LucideIcons.save),
              tooltip: '保存离线资料',
              onPressed: busy || changed ? null : () => save(kit),
            ),
        ],
      ),
      bottomNavigationBar: error == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              children: [
                SizedBox(
                  height: 4,
                  child: busy ? const LinearProgressIndicator() : null,
                ),
                if (!busy && kit == null)
                  OutlinedButton.icon(
                    icon: const Icon(LucideIcons.refreshCw),
                    label: const Text('重新读取'),
                    onPressed: load,
                  ),
                if (kit != null) ...[
                  Text(
                    order.current.route,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (changed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('订单已变更，请复核日期与城市'),
                      trailing: IconButton(
                        tooltip: '确认已核对',
                        icon: const Icon(LucideIcons.check),
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                kit.revision = order.history.length;
                                modified = true;
                              }),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final start in [true, false])
                        TextButton.icon(
                          icon: const Icon(LucideIcons.calendarDays),
                          label: Text(
                            '${start ? "从" : "至"} ${isoDay(start ? kit.start : kit.end)}',
                          ),
                          onPressed: busy ? null : () => date(kit, start),
                        ),
                    ],
                  ),
                  TextField(
                    controller: query,
                    enabled: !busy,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => search(),
                    onChanged: (_) {
                      if (results.isNotEmpty) setState(() => results = []);
                    },
                    decoration: InputDecoration(
                      labelText: '天气查询城市',
                      helperText: 'Open-Meteo · 城市名和坐标',
                      suffixIcon: IconButton(
                        tooltip: '查找城市',
                        icon: const Icon(LucideIcons.search),
                        onPressed: busy ? null : search,
                      ),
                    ),
                  ),
                  for (final item in results)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.label),
                      subtitle: Text(item.zone),
                      trailing: const Icon(LucideIcons.mapPin),
                      onTap: busy
                          ? null
                          : () => setState(() {
                              kit.select(item);
                              modified = true;
                              borderCountry = null;
                              query.clear();
                              results = [];
                            }),
                    ),
                  if (city != null) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(city.label),
                      subtitle: Text(city.zone),
                      trailing: IconButton(
                        tooltip: '更新天气',
                        icon: const Icon(LucideIcons.cloudSun),
                        onPressed: busy ? null : () => fetch(kit),
                      ),
                    ),
                    if (kit.fetched != null) ...[
                      Text(
                        '预报覆盖 ${kit.days.length}/${kit.totalDays} 天 · ${localStamp(kit.fetched!)} 获取',
                      ),
                      if (DateTime.now().difference(kit.fetched!) >=
                          const Duration(hours: 24))
                        const Text('预报已超过 24 小时，请更新'),
                      for (final d in kit.days)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text('${d.date} · ${d.low} 至 ${d.high} °C'),
                          subtitle: d.rain == null
                              ? null
                              : Text('降水概率 ${d.rain}%'),
                        ),
                      external('天气来源 · Open-Meteo', 'https://open-meteo.com/'),
                    ],
                    if (borderRegion(city.code) == null)
                      const Text('暂无当地官方链接，请向目的地使领馆核对'),
                  ],
                  borders(kit),
                  const Divider(),
                  Text(
                    '行李与证件 · ${kit.packing.where(kit.checked.contains).length}/${kit.packing.length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final task in kit.packing)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(task),
                      value: kit.checked.contains(task),
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              modified = true;
                              if (v == true) {
                                kit.checked.add(task);
                              } else {
                                kit.checked.remove(task);
                              }
                            }),
                    ),
                  TextFormField(
                    controller: notes,
                    enabled: !busy,
                    minLines: 4,
                    maxLines: 10,
                    maxLength: 5000,
                    decoration: const InputDecoration(
                      labelText: '离线备注',
                      hintText: '入境要求、查验时间、紧急联系和住宿地址',
                    ),
                    onChanged: (v) => setState(() {
                      kit.notes = v;
                      modified = true;
                    }),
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
