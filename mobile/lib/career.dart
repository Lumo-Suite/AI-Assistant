import 'dart:convert';

import 'agenda.dart';
import 'actions.dart';
import 'knowledge.dart';
import 'life_history.dart';

typedef SkillEvidence = ({String term, int? line, String? excerpt});
typedef JobReview = ({Activity history, Deadline? follow});

List<String> customerSummary(
  List<Activity> events,
  List<Deadline> tasks,
  DateTime now,
) {
  final today = day(now);
  Activity? contact, stage;
  for (final entry in events) {
    if (entry.date.isAfter(today)) continue;
    if (entry.kind == ActivityKind.conversation &&
        (contact == null || !entry.date.isBefore(contact.date))) {
      contact = entry;
    }
    if (const {
          ActivityKind.opportunity,
          ActivityKind.proposal,
          ActivityKind.won,
          ActivityKind.lost,
        }.contains(entry.kind) &&
        (stage == null || !entry.date.isBefore(stage.date))) {
      stage = entry;
    }
  }
  final open = tasks.where((d) => d.completed == null).toList()
    ..sort((a, b) => a.due.compareTo(b.due));
  return [
    if (stage != null) '当前阶段 · ${stage.label}',
    if (contact != null) '最近沟通 · ${isoDay(contact.date)} · ${contact.detail}',
    if (open.isNotEmpty)
      '${open.first.due.isBefore(today) ? "逾期" : "下一步"} · ${isoDay(open.first.due)} · ${open.first.action}',
  ];
}

List<SkillEvidence> matchResume(String resume, String requirements) {
  if (resume.trim().isEmpty) throw const FormatException('请先填写或导入简历正文');
  final terms = <String, String>{};
  for (final value in requirements.split(RegExp('[、,，;；\r\n]'))) {
    final term = value.trim();
    if (term.isEmpty) continue;
    if (term.length > 60) throw const FormatException('单项要求请控制在 60 字以内');
    terms.putIfAbsent(term.toLowerCase(), () => term);
  }
  if (terms.isEmpty || terms.length > 30) {
    throw const FormatException('请填写 1 至 30 项职位要求');
  }
  final lines = const LineSplitter().convert(resume);
  return terms.values.map((term) {
    // Keep technical names literal, including C++, C# and .NET.
    final leftBoundary = RegExp(r'^[a-zA-Z0-9]').hasMatch(term)
        ? r'(^|[^a-zA-Z0-9_])'
        : '';
    final rightBoundary = RegExp(r'[a-zA-Z0-9+#]$').hasMatch(term)
        ? r'(?![a-zA-Z0-9_+#])'
        : '';
    final pattern = RegExp(
      '$leftBoundary${RegExp.escape(term)}$rightBoundary',
      caseSensitive: false,
    );
    for (final (i, line) in lines.indexed) {
      final match = pattern.firstMatch(line);
      if (match == null) continue;
      final start = match.end - term.length;
      final left = (start - 36).clamp(0, start);
      final right = (match.end + 50).clamp(match.end, line.length);
      final excerpt =
          '${left == 0 ? "" : "…"}${line.substring(left, right).trim()}${right == line.length ? "" : "…"}';
      return (term: term, line: i + 1, excerpt: excerpt);
    }
    return (term: term, line: null, excerpt: null);
  }).toList();
}

JobReview jobReview({
  required String title,
  required String source,
  required List<SkillEvidence> evidence,
  required DateTime date,
  DateTime? follow,
}) {
  if (title.trim().isEmpty ||
      title.trim().length > 80 ||
      source.trim().isEmpty ||
      evidence.isEmpty) {
    throw const FormatException('请填写职位、来源和职位要求');
  }
  final hits = evidence
      .where((e) => e.line != null)
      .map((e) => '${e.term}（第${e.line}行）');
  final missing = evidence.where((e) => e.line == null).map((e) => e.term);
  final summary = [
    title.trim(),
    source.trim(),
    if (hits.isNotEmpty) '简历提及 · ${hits.join("、")}',
    if (missing.isNotEmpty) '未找到 · ${missing.join("、")}',
  ].join('\n');
  if (summary.length > 500) {
    throw const FormatException('匹配摘要超过 500 字，请精简要求或来源');
  }
  return (
    history: Activity(ActivityKind.match, day(date), summary),
    follow: follow == null
        ? null
        : Deadline('跟进 · ${title.trim()}', day(follow), lead: 0),
  );
}
