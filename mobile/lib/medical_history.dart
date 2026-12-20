import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'care.dart';
import 'health_share_page.dart';
import 'lab_report.dart';
import 'memory_store.dart';

class MedicalHistory extends StatefulWidget {
  const MedicalHistory({super.key, this.care, this.labs, this.member});
  final MemoryStore? care, labs;
  final String? member;
  @override
  State<MedicalHistory> createState() => _MedicalHistoryState();
}

typedef _Entry = ({String member, DateTime date, Care? care, LabReport? lab});

class _MedicalHistoryState extends State<MedicalHistory> {
  late final care = widget.care ?? careStore();
  late final labs = widget.labs ?? DeviceMemoryStore(name: 'assistant.lab.v1');
  List<_Entry> records = [];
  late String? member = widget.member;
  int? year;
  bool busy = false, failed = false;
  int generation = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () {
        generation++;
        setState(() {
          records = [];
          member = null;
          year = null;
          busy = false;
        });
      },
      onShow: refresh,
    );

    refresh();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy) return;
    final request = ++generation;
    setState(() {
      busy = true;
      failed = false;
      records = [];
    });
    try {
      final personal = (await care.read()).map(Care.decode).toList();
      if (!mounted || request != generation) return;
      final reports = (await labs.read()).map(LabReport.new);
      final items = <_Entry>[
        for (final c in personal)
          if (c.kind == CareKind.note || c.kind == CareKind.expense)
            (member: c.owner, date: c.start, care: c, lab: null),
        for (final r in reports)
          (member: r.member, date: r.record.date, care: null, lab: r),
      ]..sort((a, b) => b.date.compareTo(a.date));
      if (!mounted || request != generation) return;
      setState(() {
        records = items;
        if (!items.any((e) => e.member == member)) member = null;
        if (!items.any((e) => e.member == member && e.date.year == year)) {
          year = null;
        }
        busy = false;
      });
    } catch (_) {
      if (!mounted || request != generation) return;
      setState(() {
        member = null;
        year = null;
        failed = true;
        busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = records.where((e) => e.member == member);
    final entries = selected
        .where((e) => year == null || e.date.year == year)
        .toList();
    final cost = entries.fold<int>(0, (n, e) => n + (e.care?.cents ?? 0));
    return Scaffold(
      appBar: AppBar(
        title: const Text('家庭健康档案'),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.fileInput),
            tooltip: '查看加密摘要',
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const HealthSharePage()),
            ),
          ),
          if (entries.isNotEmpty)
            IconButton(
              icon: const Icon(LucideIcons.share2),
              tooltip: '分享健康摘要',
              onPressed: () {
                final name = member!;
                final lines = <String>[
                  for (final e in entries)
                    if (e.care case final c?)
                      '${isoDay(e.date)} · ${c.kind.label} · ${c.title}${c.cents == null ? "" : " · ¥${yuan(c.cents!)}"}'
                    else
                      for (final v in e.lab!.values)
                        '${isoDay(e.date)} · ${v.name} ${v.value} ${v.unit}\n参考区间 ${v.lower} ~ ${v.upper}${v.outside ? " · 请联系专业医务人员复核" : ""}',
                ];
                Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => HealthSharePage(member: name, lines: lines),
                  ),
                );
              },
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
                  if (busy)
                    const LinearProgressIndicator()
                  else if (failed)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.refreshCw),
                      label: const Text('档案读取失败，重新加载'),
                      onPressed: refresh,
                    )
                  else if (records.isEmpty)
                    const Center(child: Text('暂无就诊、费用或体检记录'))
                  else if (widget.member != null)
                    Text(
                      widget.member!,
                      style: Theme.of(context).textTheme.titleMedium,
                    )
                  else
                    DropdownButton<String>(
                      isExpanded: true,
                      value: member,
                      hint: const Text('选择成员'),
                      items: [
                        for (final value
                            in records.map((e) => e.member).toSet())
                          DropdownMenuItem(
                            value: value,
                            child: Text(value, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        member = v;
                        year = null;
                      }),
                    ),
                  if (entries.isNotEmpty) ...[
                    DropdownButton<int>(
                      isExpanded: true,
                      value: year ?? 0,
                      items: [
                        const DropdownMenuItem(value: 0, child: Text('全部年份')),
                        for (final y
                            in selected.map((e) => e.date.year).toSet())
                          DropdownMenuItem(value: y, child: Text('$y 年')),
                      ],
                      onChanged: (v) =>
                          setState(() => year = v == 0 ? null : v),
                    ),
                    Text(
                      '医疗费用 · ¥${yuan(cost)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final e in entries)
                      if (e.lab case final report?)
                        ExpansionTile(
                          key: ValueKey(report.record.id),
                          tilePadding: EdgeInsets.zero,
                          title: Text(report.record.title),
                          subtitle: Text('${isoDay(e.date)} · 体检报告'),
                          children: [
                            for (final v in report.values)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text('${v.name} · ${v.value} ${v.unit}'),
                                subtitle: Text(
                                  [
                                    '参考区间 ${v.lower} ~ ${v.upper}',
                                    if (v.outside) '超出报告参考区间，请联系专业医务人员复核',
                                  ].join('\n'),
                                ),
                              ),
                          ],
                        )
                      else if (e.care case final c?)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(c.title),
                          subtitle: Text(
                            [
                              '${isoDay(e.date)} · ${c.kind.label}',
                              if (c.cents != null) '¥${yuan(c.cents!)}',
                            ].join(' · '),
                          ),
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
}
