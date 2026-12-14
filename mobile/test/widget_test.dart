import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/pairing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  testWidgets('wide schedule, explicit date and undo reschedule', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1160, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = Agenda(SharedPreferencesAsync());
    final today = day(DateTime.now());
    await tester.pumpWidget(Assistant(agenda: data));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '寄送合同');
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    expect(data.entries.single.date, day(today, 7));
    await tester.tap(find.byTooltip('事项操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移到${relativeDay(day(today, 8), today)}').first);
    await tester.pumpAndSettle();
    expect(data.entries.single.date, day(today, 8));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(data.entries.single.date, day(today, 7));
    await tester.enterText(find.byType(TextField), '明天回电');
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    expect(data.entries.first.date, day(today, 1));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('select template items, prevent duplicates and undo batch', (
    tester,
  ) async {
    final data = Agenda(SharedPreferencesAsync());
    await tester.pumpWidget(Assistant(agenda: data));
    await tester.pumpAndSettle();
    final items = templates['邮件跟进']!;
    Future<void> tapText(String label) async {
      final finder = find.text(label).last;
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tapText('邮件跟进');
    await tapText(items.first);
    await tapText('添加 2 项');
    expect(data.entries.map((e) => e.title), items.skip(1));
    await tapText('邮件跟进');
    expect(find.text('已添加'), findsNWidgets(2));
    await tapText('添加 1 项');
    expect(data.entries.length, 3);
    await tapText('撤销');
    expect(data.entries.length, 2);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('overdue filter, clear search and transfer to an unsent draft', (
    tester,
  ) async {
    final data = Agenda(SharedPreferencesAsync());
    await data.replace([
      Entry('客户回电', day(DateTime.now(), -1)),
      Entry('问酒店', day(DateTime.now())),
    ]);
    await tester.pumpWidget(Assistant(agenda: data));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('逾期'));
    await tester.pumpAndSettle();
    expect(find.text('问酒店'), findsNothing);
    await tester.enterText(find.byType(TextField), '无结果');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('事项操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('转到电脑页草稿'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '客户回电',
    );
    expect(find.text('未连接'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  test('calendar boundaries and next Monday', () {
    final now = DateTime(2026, 12, 31, 23, 55);
    expect(recognize('明天起飞', now), DateTime(2027, 1, 1));
    expect(recognize('下周一出发', now), DateTime(2027, 1, 4));
    expect(recognize('下周天', now), DateTime(2027, 1, 10));
    expect(recognize('确定明天行程', now), isNull);
  });
  test('private HTTPS and exact fingerprint required', () {
    final qr = 'https://192.168.3.8:3412/#${'a' * 32}.${'F' * 64}';
    expect(Pairing.parse(qr).fingerprint, 'f' * 64);
    for (final invalid in [
      qr.substring(0, qr.length - 1),
      qr.replaceFirst('https', 'http'),
      qr.replaceFirst('192.168.3.8', 'example.com'),
      qr.replaceFirst('192.168.3.8', '192.168.3.800'),
      qr.replaceFirst('192.168.3.8', '8.8.8.8'),
    ]) {
      expect(() => Pairing.parse(invalid), throwsFormatException);
    }
  });
  testWidgets('capture, complete, restore and filter on small screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = Agenda(SharedPreferencesAsync());
    await tester.pumpWidget(Assistant(agenda: data));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '明天核对航班');
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    expect(find.text('核对航班'), findsOneWidget);
    expect(data.entries.single.date, day(DateTime.now(), 1));
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    final again = Agenda(SharedPreferencesAsync());
    await again.read();
    expect(again.entries.single.done, isTrue);
    await tester.tap(find.text('清单'));
    await tester.pumpAndSettle();
    expect(find.text('已完成'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '其他');
    await tester.pumpAndSettle();
    expect(find.text('核对航班'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
