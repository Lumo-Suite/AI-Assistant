import 'dart:convert';

import 'package:ai_assistant/actions.dart';
import 'package:ai_assistant/ledger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('money totals, edits, deletes and calendar months', () {
    final date = DateTime(2026, 12, 31);
    final first = Bill(date, '餐饮', -2910, '午餐');
    final book = Book(
      [
        first,
        Bill(date, '工资', 300000, '工资'),
        Bill(DateTime(2027), '购物', -900, ''),
      ],
      {'2026-12': 150000},
    );
    final restored = Book.decode(jsonEncode(book));
    final summary = Totals(restored.month(date));
    expect(summary.spent, 2910);
    expect(summary.net, 297090);
    expect(summary.categories['餐饮'], 2910);
    expect(restored.budgets[Book.key(date)], 150000);
    final edited = restored.put(Bill(date, '交通', -1090, '', id: first.id));
    expect(Totals(edited.month(date)).net, 298910);
    expect(Totals(edited.remove(first).month(date)).spent, 0);
    expect(yuan(-5), '-0.05');
    expect(parseCents('0.01'), 1);
    expect(() => parseCents('1.234'), throwsFormatException);
    expect(splitAmount('100', '3'), '1 人各付 33.34 元，2 人各付 33.33 元');
  });
  test('routes and service links', () {
    expect(route('午餐 28 元'), ActionKind.money);
    expect(route('100 元 3 人分摊'), ActionKind.split);
    expect(route('明天有什么安排'), ActionKind.brief);
    final now = DateTime(2026, 12, 15);
    Uri uri(ActionKind kind, String text, DateTime end) => destination(
      kind,
      value: text,
      start: now,
      now: now,
      end: end,
      detail: '合同 & 进度',
      body: '正文',
    );
    expect(
      uri(ActionKind.mail, 'me@example.com', now).queryParameters['subject'],
      '合同 & 进度',
    );
    expect(
      () => uri(ActionKind.mail, 'me@example.com?cc=x', now),
      throwsFormatException,
    );
    expect(() => uri(ActionKind.hotel, '上海', now), throwsFormatException);
    expect(
      uri(
        ActionKind.hotel,
        '上海',
        DateTime(2026, 12, 17),
      ).queryParameters['checkout'],
      '2026-12-17',
    );
  });
  testWidgets('review lunch before saving, budget overrun and reload', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await tester.pumpWidget(
      const MaterialApp(home: LedgerPage(query: '午餐 28 元')),
    );
    await tester.pumpAndSettle();
    expect(find.text('28'), findsOneWidget);
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    }

    await tap('保存');
    expect(find.text('-28.00'), findsWidgets);
    await tester.scrollUntilVisible(find.text('午餐'), 100);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, '午餐'),
        matching: find.text('-28.00'),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(find.text('设置月预算'), -100);
    await tester.ensureVisible(find.text('设置月预算'));
    await tester.pumpAndSettle();
    await tap('设置月预算');
    await tester.enterText(find.byType(TextField), '20');
    await tap('保存');
    expect(find.text('已超支 ¥8.00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const MaterialApp(home: LedgerPage(query: '')));
    await tester.pumpAndSettle();
    expect(find.text('已超支 ¥8.00'), findsOneWidget);
  });
}
