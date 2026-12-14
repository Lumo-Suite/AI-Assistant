import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/remote.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test(
    'clean numbered tasks, completed items, whitespace and year rollover',
    () {
      final now = DateTime(2026, 12, 31);
      final lines = taskLines(
        '计划\n1. 明天 核对酒店\n2、 下周一：回复\n- [x] 已订票\n- [ ] 明天核对酒店\n附注',
      );
      final tasks = planLines(lines, now, now);
      expect(tasks.map((e) => e.title), ['核对酒店', '回复']);
      expect(tasks.map((e) => e.date), [
        DateTime(2027, 1, 1),
        DateTime(2027, 1, 4),
      ]);
      expect(taskLines('说明\n- [x] 结束'), isEmpty);
      expect(taskLines('A\r\nB\nA'), ['A', 'B']);
      expect(recognize('明天 核对航班', now), DateTime(2027, 1, 1));
    },
  );
  test(
    'history only includes distinct personal completions in current session',
    () {
      final history = Conversation();
      final snap = {
        'taskId': '1',
        'personal': true,
        'status': '已完成',
        'text': '问题',
        'result': '回答',
      };
      history.add({...snap, 'status': '执行中'});
      history.add({...snap, 'personal': false});
      expect(history.turns, isEmpty);
      history.add(snap);
      history.add(snap);
      expect(history.turns.single.answer, '回答');
      for (int i = 2; i <= 51; i++) {
        history.add({...snap, 'taskId': '$i', 'text': '问题$i'});
      }
      expect(history.turns.length, 50);
      expect(history.turns.first.question, '问题51');
      history.clear();
      expect(history.turns, isEmpty);
    },
  );
  testWidgets('review, deduplicate, commit and undo pasted tasks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final data = Agenda(SharedPreferencesAsync());
    final now = day(DateTime.now());
    await data.replace([Entry('开会', now)]);
    await tester.pumpWidget(Assistant(agenda: data));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量添加'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.enterText(find.byType(TextField).last, '开会\n明天 核对航班\n后天 发邮件');
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览事项'));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.textContaining('已重复'), findsOneWidget);
    expect(data.entries.length, 1);
    await tester.tap(find.text('添加 2 项'));
    await tester.pumpAndSettle();
    expect(data.entries.length, 3);
    expect(data.entries.first.date, day(now, 1));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(data.entries.single.title, '开会');
    await tester.pumpWidget(const SizedBox());
  });
}
