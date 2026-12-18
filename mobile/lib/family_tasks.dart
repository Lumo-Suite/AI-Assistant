import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';

typedef FamilyRow = ({Memory record, Deadline item});

List<FamilyRow> familyRows(Iterable<Memory> records) {
  final rows = [
    for (final m in records)
      if (m.searchable &&
          (m.subject == Subject.family || m.subject == Subject.pet))
        for (final d in m.deadlines) (record: m, item: d),
  ];
  rows.sort((a, b) => a.item.due.compareTo(b.item.due));
  return rows;
}

class FamilyTasks extends StatefulWidget {
  const FamilyTasks({super.key, required this.records});
  final List<Memory> records;
  @override
  State<FamilyTasks> createState() => _FamilyTasksState();
}

class _FamilyTasksState extends State<FamilyTasks> {
  String? assignee;
  FamilyTask? kind;
  Scope scope = Scope.open;
  @override
  Widget build(BuildContext context) {
    final today = day(DateTime.now());
    final rows = familyRows(widget.records);
    final owners = rows.map((r) => r.item.assignee).toSet().toList()..sort();
    final filtered = rows.where((r) {
      final d = r.item;
      if (assignee != null && d.assignee != assignee ||
          kind != null && d.task != kind) {
        return false;
      }
      return switch (scope) {
        Scope.all => true,
        Scope.open => d.completed == null,
        Scope.late => d.completed == null && d.due.isBefore(today),
        Scope.finished => d.completed != null,
      };
    }).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('家庭分工')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: filtered.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButton<String?>(
                              isExpanded: true,
                              value: assignee,
                              hint: const Text('所有成员'),
                              items: [
                                const DropdownMenuItem(
                                  value: null,
                                  child: Text('所有成员'),
                                ),
                                for (final name in owners)
                                  DropdownMenuItem(
                                    value: name,
                                    child: Text(
                                      name.isEmpty ? '未分配' : name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) => setState(() => assignee = v),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButton<FamilyTask?>(
                              isExpanded: true,
                              value: kind,
                              hint: const Text('所有类别'),
                              items: [
                                const DropdownMenuItem(
                                  value: null,
                                  child: Text('所有类别'),
                                ),
                                for (final task in FamilyTask.values)
                                  DropdownMenuItem(
                                    value: task,
                                    child: Text(task.label),
                                  ),
                              ],
                              onChanged: (v) => setState(() => kind = v),
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final s in Scope.values)
                            ChoiceChip(
                              label: Text(s.title),
                              selected: scope == s,
                              showCheckmark: false,
                              onSelected: (_) => setState(() => scope = s),
                            ),
                        ],
                      ),
                      if (filtered.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('暂无符合条件的家庭事项'),
                        ),
                    ],
                  );
                }
                final row = filtered[i - 1];
                final d = row.item;
                final late = d.completed == null && d.due.isBefore(today);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(d.label),
                  subtitle: Text(
                    [
                      row.record.title,
                      isoDay(d.due),
                      if (d.completed != null) '已完成' else if (late) '逾期',
                      if (d.period != RepeatPeriod.once) d.period.label,
                      if (d.snoozed != null) '延至 ${isoDay(d.alert)} 提醒',
                    ].join(' · '),
                  ),
                  leading: Icon(
                    d.completed != null
                        ? LucideIcons.circleCheck
                        : late
                        ? LucideIcons.clockAlert
                        : LucideIcons.calendarDays,
                    color: late ? Theme.of(context).colorScheme.error : null,
                  ),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => Navigator.pop(context, row.record),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
