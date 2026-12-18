import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/review_filter.dart';
import 'package:ai_assistant/statement.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('phone keyboard leaves the filtered confirmation visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ImportReview(
          data: Book([], {}),
          address: 'billing@example.invalid',
          onIgnore: (_) async {},
          plan: ImportPlan([
            Bill(DateTime(2026, 12, 17), '交通', -200, '公交'),
          ], []),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '公交');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(find.text('确认导入 1 笔')).dy, lessThan(268));
    expect(find.text('确认导入 1 笔').hitTestable(), findsOneWidget);
  });
  final day = DateTime(2026, 12, 17);
  final bill = Bill(day, '交通', -200, '地铁 Metro');
  final other = Bill(day, '购物', -1200, '便利店');
  final deposit = Bill(day, '工资', 200, '奖金');
  final card = Position(FinanceKind.card, '示例银行', 5200, day, paid: 5000);
  test('matches date, case, exact cents and outstanding card balance', () {
    final f = ReviewFilter(ReviewKind.expense, '2026-12 metro ￥2.0');
    expect(f.bill(bill, false), isTrue);
    expect(f.bill(deposit, false), isFalse);
    expect(ReviewFilter(ReviewKind.all, '¥2').bill(other, false), isFalse);
    expect(ReviewFilter(ReviewKind.card, '示例 ¥2').card(card), isTrue);
    expect(ReviewFilter(ReviewKind.income, '').card(card), isFalse);
    expect(duplicateBills([bill], [deposit, other]), isEmpty);
  });

  testWidgets(
    '500 rows and a card, filtered ignore leaves hidden entries alone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ImportPlan? ignored;
      await tester.pumpWidget(
        MaterialApp(
          home: ImportReview(
            data: Book([], {}),
            address: 'billing@example.invalid',
            onIgnore: (plan) async {
              ignored = plan;
            },
            plan: ImportPlan(
              [
                for (int i = 0; i < 499; i++)
                  Bill(day, '购物', -1000 - i, '商户$i'),
                bill,
              ],
              [],
              [card],
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '地铁 ¥2');
      await tester.pumpAndSettle();
      expect(find.text('确认导入 1 笔'), findsOneWidget);
      expect(find.text('支出 ¥2.00'), findsOneWidget);
      await tester.tap(find.byTooltip('忽略所选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认忽略'));
      await tester.pumpAndSettle();
      expect(ignored!.rows.single.id, bill.id);
      expect(ignored!.positions, isEmpty);
      expect(find.text('没有匹配的记录'), findsOneWidget);
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(find.text('确认导入 500 笔'), findsOneWidget);
    },
  );

  testWidgets(
    'exclude duplicates respects manual choices and comparison shows both sources',
    (tester) async {
      final existing = Bill(day, '交通', -200, '旧流水');
      await tester.pumpWidget(
        MaterialApp(
          home: ImportReview(
            data: Book([existing], {}),
            plan: ImportPlan([other, bill, Bill(day, '其他', -200, '同批流水')], []),
          ),
        ),
      );
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('对照重复记录').first);
      await tester.pumpAndSettle();
      expect(find.text('旧流水'), findsOneWidget);
      expect(find.text('同批流水'), findsOneWidget);
      await tester.tap(find.text('仍要勾选'));
      await tester.pumpAndSettle();
      expect(find.text('确认导入 1 笔'), findsOneWidget);
      await tester.tap(find.byTooltip('批量选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('排除重复 · 2 笔'));
      await tester.pumpAndSettle();
      expect(find.text('确认导入 0 笔'), findsOneWidget);
    },
  );

  testWidgets(
    'only selected filtered income is persisted, history and budget retained',
    (tester) async {
      Book? result;
      final book = Book(
        [],
        {'2026-12': 3000},
        [card],
      ).settle(card, date: day, amount: 100);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.push<Book>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => ImportReview(
                        data: book,
                        plan: ImportPlan(
                          [bill, deposit],
                          [],
                          [Position(FinanceKind.card, '另一张卡', 9000, day)],
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('核对'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('核对'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('筛选账单'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<ReviewKind>, '收入'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认导入 1 笔'));
      await tester.pumpAndSettle();
      expect(result!.items.single.id, deposit.id);
      expect(result!.positions.single.id, card.id);
      expect(result!.history, book.history);
      expect(result!.budgets, book.budgets);
    },
  );
}
