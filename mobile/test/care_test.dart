import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/care_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final start = DateTime(2026, 12, 31, 9);
  test('weekly minutes, missed sessions and next day survive reloading', () {
    final week = ExerciseWeek(61, [5, 1, 3, 5]);
    expect(week.summary, '周一 21 分钟 · 周三 20 分钟 · 周五 20 分钟');
    expect(week.duration(7), 0);
    final plan = Care(CareKind.exercise, '步行', '本人', start, week: week);
    expect(plan.next, DateTime(2027, 1, 1, 9));
    final actual = DateTime(2027, 1, 12, 10);
    final updated = Care.decode(plan.complete(actual).record());
    expect(updated.next, DateTime(2027, 1, 13, 9));
    expect(updated.times, [actual]);
    expect(updated.change(times: []).next, plan.next);
    expect(updated.change(paused: true).due(DateTime(2027, 2)), isFalse);
    expect(() => ExerciseWeek(30, []), throwsFormatException);
    expect(() => ExerciseWeek(1, [2, 3]), throwsFormatException);
    expect(() => ExerciseWeek(30, [8]), throwsFormatException);
    expect(
      () => Care(CareKind.medicine, '用药', '本人', start, week: week),
      throwsFormatException,
    );
    expect(
      () => Care(CareKind.exercise, '跑步', '本人', start, week: week, interval: 7),
      throwsFormatException,
    );
  });
  testWidgets('small phone creates a weekly plan from the preview', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = TestStore();
    await t.pumpWidget(MaterialApp(home: CarePage(store: store)));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('新增健康记录'));
    await t.enterText(find.byKey(const ValueKey('内容与目标')), '步行');
    await tap(find.text('按训练日分配运动时长'));
    await t.enterText(find.byKey(const ValueKey('每周总分钟数')), '61');
    await tap(find.text('周一'));
    await tap(find.text('周三'));
    expect(find.textContaining('周一 31 分钟 · 周三 30 分钟'), findsOneWidget);
    await tap(find.text('保存'));
    final plan = Care.decode(store.rows.single);
    expect(plan.week!.minutes, 61);
    expect(plan.week!.weekdays, [1, 3]);
    expect(plan.title, '步行');
    await t.pumpWidget(const SizedBox());
  });
  test('nutrition and no system health data in manual diary', () {
    final meal = Meal(150, 10, 5, 20);
    expect(meal.calories, 247.5);
    expect(() => Meal(100, 50, 51, 0), throwsFormatException);
    final row = Care(CareKind.meal, '午餐', '本人', start, meal: meal).record();
    expect(row.allowed, isFalse);
    expect(Care.decode(row).meal!.calories, 247.5);
  });
  test('recurrence skips missed slots without inventing completions', () {
    final c = Care(CareKind.medicine, '按医嘱用药', '本人', start, interval: 7);
    expect(c.due(DateTime(2026, 12, 31, 8)), isFalse);
    expect(c.change(paused: true).due(start), isFalse);
    final late = DateTime(2027, 1, 16, 10);
    final next = Care.decode(c.complete(late).record());
    expect(next.next, DateTime(2027, 1, 21, 9));
    expect(next.times, [late]);
    expect(() => next.complete(late), throwsFormatException);
    expect(Care(CareKind.visit, '复诊', '家人', start).complete(late).next, isNull);
  });
  testWidgets('small phone pause, resume, complete and undo', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final row = Care(
      CareKind.exercise,
      '步行 15 分钟',
      '本人',
      DateTime(2020, 1, 1),
      interval: 1,
    );
    final store = TestStore()..rows = [row.record()];
    await t.pumpWidget(MaterialApp(home: CarePage(store: store)));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    final title = find.text('步行 15 分钟 · 本人');
    await tap(title);
    await tap(find.byTooltip('暂停计划'));
    expect(Care.decode(store.rows.single).paused, isTrue);
    await tap(title);
    await tap(find.byTooltip('恢复计划'));
    await tap(title);
    await tap(find.text('记录完成'));
    expect(Care.decode(store.rows.single).times, hasLength(1));
    await tap(title);
    await tap(find.byTooltip('撤销最近完成'));
    expect(Care.decode(store.rows.single).times, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
