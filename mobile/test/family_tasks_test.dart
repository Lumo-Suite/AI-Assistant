import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/family_tasks.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/library_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final today = day(DateTime.now());
  final record = Memory(
    subject: Subject.family,
    title: '周末计划',
    body: '清单',
    date: today,
    deadlines: [
      for (final name in ['小明', '小红'])
        Deadline(
          '水果',
          day(today, -1),
          task: FamilyTask.shopping,
          assignee: name,
        ),
      Deadline('取快递', today),
    ],
  );
  test('legacy, archived, private and shared responsibility stay separate', () {
    final old = Deadline.decode({
      'action': '取快递',
      'due': record.deadlines.last.toJson()['due'],
      'lead': 7,
    });
    expect(old.toJson(), record.deadlines.last.toJson());
    final saved = Memory.decode(jsonDecode(jsonEncode(record)));
    final done = saved.deadlines.first.defer(today).finish(today);
    final next = saved.change(deadlines: [done, ...saved.deadlines.skip(1)]);
    final rows = familyRows([
      next,
      saved.change(allowed: false, reminderOnly: true),
      saved.change(archived: true),
      saved.change(subject: Subject.customer),
    ]);
    expect(rows.length, 3);
    expect(
      rows.singleWhere((r) => r.item.completed != null).item.assignee,
      '小明',
    );
    expect(
      rows.singleWhere((r) => r.item.assignee == '小红').item.completed,
      isNull,
    );
    expect(done.reset().label, '采购 · 水果 · 小明');
    expect(() => saved.change(deadlines: [done, done]), throwsFormatException);
    final pet = Deadline(
      '复查',
      today,
      task: FamilyTask.checkup,
      assignee: '小红',
      period: RepeatPeriod.yearly,
    );
    final advanced = Deadline.decode(jsonDecode(jsonEncode(pet.finish(today))));
    expect(advanced.assignee, '小红');
    expect(advanced.due.year, today.year + 1);
    expect(advanced.task, FamilyTask.checkup);
  });
  testWidgets(
    'phone filters by person and category, opens source and saves a yearly birthday',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore()..rows = [record];
      await t.pumpWidget(
        MaterialApp(
          home: LibraryPage(entries: const [], store: store),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        if (f.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            f,
            140,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('管理记忆'));
      await tap(find.byTooltip('家庭分工'));
      await tap(find.text('所有成员').last);
      await tap(find.text('小红').last);
      expect(find.text('采购 · 水果 · 小明'), findsNothing);
      await tap(find.text('所有类别').last);
      await tap(find.text('采购').last);
      await tap(find.widgetWithText(ChoiceChip, '逾期'));
      await tap(find.text('采购 · 水果 · 小红'));
      await tap(find.text('添加到期事项'));
      await tap(find.text('家庭日程').last);
      await tap(find.text('生日').last);
      expect(find.text('每年'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextFormField, '负责人（选填）'), '小明');
      await t.enterText(find.widgetWithText(TextFormField, '事项名称'), '准备蛋糕');
      await t.pumpAndSettle();
      await tap(find.text('确认'));
      await tap(find.text('保存记忆'));
      final task = store.rows.single.deadlines.last;
      expect(task.period, RepeatPeriod.yearly);
      expect(task.label, '生日 · 准备蛋糕 · 小明');
      expect(t.takeException(), isNull);
    },
  );
}
