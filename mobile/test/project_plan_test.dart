import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/project_page.dart';
import 'package:ai_assistant/project_plan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 12, 31);
  test('brief respects consent, snooze, completed, recurring and archived milestones', () {
    final p = Memory(
      subject: Subject.project,
      title: '发版',
      body: '内部资料',
      date: today,
      deadlines: [
        Deadline('逾期', DateTime(2026, 12, 30)),
        Deadline('完成', today).finish(today),
        Deadline('延后', today).defer(DateTime(2027, 1, 1)),
        Deadline('周期', today, period: RepeatPeriod.monthly),
      ],
    );
    final tasks = activeProjects([
      p.change(archived: true),
      p.change(allowed: false),
      p.change(subject: Subject.family),
      p.change(deadlines: [p.deadlines[2]]),
      p.change(deadlines: [Deadline('其他', DateTime(2027, 1, 1))]),
      p,
    ], today);
    expect(tasks.length, 2);
    expect(tasks.first.label, '完成 1/3 · 逾期 1 项 · 2026-12-30 · 逾期');
    expect(tasks.last.next.action, '其他');
  });
  test('project preview skips checked and existing items and honors dates', () {
    final existing = [Deadline('准备', today)];
    final rows = splitProject(
      '- [x] 讨论\n- [ ] 准备\n2. 设计\n2027-01-04 定稿',
      today,
      existing,
    );
    expect(rows.map((r) => r.action), ['设计', '定稿']);
    expect(rows.first.due, DateTime(2027, 1, 1));
    expect(rows.last.alert, DateTime(2027, 1, 1));
    expect(
      () => splitProject('2027-02-29 交付', today, []),
      throwsFormatException,
    );
    expect(() => splitProject('准备', today, existing), throwsFormatException);
    expect(
      () => splitProject(List.filled(101, '交付').join('\n'), today, []),
      throwsFormatException,
    );
  });
  test('progress excludes recurring work and shows concentration and overdue risks', () {
    final report = projectReport('交付', '客户会议', [
      Deadline('验收', today).finish(today),
      Deadline('周报', today, period: RepeatPeriod.monthly),
      Deadline('修订', DateTime(2026, 12, 30)),
      for (final name in ['开发', '复核', '上线']) Deadline(name, today),
    ], today);
    expect(report, contains('完成 1/5 · 20%'));
    expect(report, contains('来源 · 客户会议'));
    expect(report, contains('交付集中 · 2026-12-31 · 3 项'));
    expect(report, contains('已逾期 · 2026-12-30 · 修订'));
    expect(report, contains('即将到期 · 2026-12-31 · 开发'));
  });
  testWidgets(
    'small screen preview can exclude a task and invalidates on edit',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        const MaterialApp(
          home: ProjectPage(body: '一\n二', existing: []),
        ),
      );
      await t.tap(find.text('预览排期'));
      await t.pumpAndSettle();
      expect(find.text('加入项目 · 2'), findsOneWidget);
      await t.tap(find.byTooltip('排除任务').first);
      await t.pumpAndSettle();
      expect(find.text('加入项目 · 1'), findsOneWidget);
      await t.enterText(find.byType(TextFormField), '新任务');
      await t.pumpAndSettle();
      expect(find.textContaining('加入项目'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
