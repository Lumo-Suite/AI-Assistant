import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';

class ProjectSummary {
  ProjectSummary(
    this.record,
    this.next,
    this.total,
    this.completed,
    this.overdue,
  );
  final Memory record;
  final Deadline next;
  final int total, completed, overdue;
  String get label => [
    '完成 $completed/$total',
    if (overdue > 0) '逾期 $overdue 项',
    '${isoDay(next.due)} · ${next.action}',
  ].join(' · ');
}

List<ProjectSummary> activeProjects(Iterable<Memory> records, DateTime now) {
  final today = day(now);
  final result = <ProjectSummary>[];
  for (final m in records) {
    if (!m.searchable || m.subject != Subject.project) continue;
    final tasks = m.deadlines
        .where((d) => d.period == RepeatPeriod.once)
        .toList();
    final pending =
        tasks
            .where(
              (d) => d.completed == null && d.snoozed?.isAfter(today) != true,
            )
            .toList()
          ..sort((a, b) => a.due.compareTo(b.due));
    if (pending.isEmpty) continue;
    result.add(
      ProjectSummary(
        m,
        pending.first,
        tasks.length,
        tasks.where((d) => d.completed != null).length,
        pending.where((d) => d.due.isBefore(today)).length,
      ),
    );
  }
  return result..sort((a, b) => a.next.due.compareTo(b.next.due));
}

List<Deadline> splitProject(
  String input,
  DateTime first,
  List<Deadline> existing,
) {
  final names = existing
      .map((item) => (item.action.trim(), isoDay(item.due)))
      .toSet();
  final result = <Deadline>[];
  var next = day(first);
  for (final (index, line) in input.split('\n').indexed) {
    var title = line.trim().replaceFirst(RegExp(r'^(?:[-*•]|\d+[、.)])\s*'), '');
    if (title.isEmpty || RegExp(r'^\[[xX]\]').hasMatch(title)) continue;
    title = title.replaceFirst(RegExp(r'^\[ \]\s*'), '');
    final date = RegExp(r'^(\d{4}-\d{1,2}-\d{1,2})(?:\s+|$)').firstMatch(title);
    if (date != null) {
      final parts = date[1]!.split('-').map(int.parse).toList();
      next = DateTime(parts[0], parts[1], parts[2]);
      if (next.year != parts[0] ||
          next.month != parts[1] ||
          next.day != parts[2]) {
        throw FormatException('第 ${index + 1} 行日期无效');
      }
      title = title.substring(date.end).trim();
    }
    if (title.isEmpty || title.length > 100) {
      throw FormatException('第 ${index + 1} 行任务名应为 1 至 100 字');
    }
    if (names.add((title, isoDay(next)))) {
      if (names.length > 100) throw const FormatException('加入后超过 100 条，请减少任务');
      result.add(Deadline(title, next, lead: 3));
    }
    next = day(next, 1);
  }
  if (result.isEmpty) throw const FormatException('没有可新增的任务');
  return result;
}

String projectReport(
  String title,
  String source,
  List<Deadline> items,
  DateTime now,
) {
  final today = day(now);
  final tasks = items.where((d) => d.period == RepeatPeriod.once).toList();
  final pending = tasks.where((d) => d.completed == null).toList()
    ..sort((a, b) => a.due.compareTo(b.due));
  final count = tasks.length - pending.length;
  final volume = <String, int>{};
  for (final task in pending) {
    volume.update(isoDay(task.due), (v) => v + 1, ifAbsent: () => 1);
  }
  return [
    '${title.trim().isEmpty ? "项目" : title.trim()} · ${isoDay(today)}',
    if (source.trim().isNotEmpty) '来源 · ${source.trim()}',
    if (tasks.isEmpty)
      '暂无单次任务'
    else
      '完成 $count/${tasks.length} · ${(100 * count / tasks.length).round()}%',
    if (tasks.length != items.length) '周期事项另计 · ${items.length - tasks.length}',
    for (final entry in volume.entries)
      if (entry.value >= 3) '交付集中 · ${entry.key} · ${entry.value} 项',
    for (final task in pending)
      '${task.due.isBefore(today)
          ? "已逾期"
          : task.due.isBefore(day(today, 4))
          ? "即将到期"
          : "待办"} · ${isoDay(task.due)} · ${task.action}',
    for (final task in tasks)
      if (task.completed != null)
        '已完成 · ${isoDay(task.completed!)} · ${task.action}',
  ].join('\n');
}
