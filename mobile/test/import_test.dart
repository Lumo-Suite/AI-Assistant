import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/statement.dart';
import 'package:ai_assistant/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ignore only selected mail rows after confirmation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final date = DateTime(2026, 12, 17);
    final a = Bill(date, '交通', -200, '公交');
    final b = Bill(date, '交通', -200, '地铁');
    ImportPlan? ignored;
    await tester.pumpWidget(
      MaterialApp(
        home: ImportReview(
          data: Book([], {}),
          plan: ImportPlan([a, b], []),
          onIgnore: (plan) async {
            ignored = plan;
          },
        ),
      ),
    );
    await tester.tap(find.byTooltip('忽略所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(ignored, isNull);
    await tester.tap(find.byTooltip('忽略所选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认忽略'));
    await tester.pumpAndSettle();
    expect(ignored!.rows.single, a);
    expect(find.textContaining('地铁'), findsOneWidget);
    expect(find.textContaining('公交'), findsNothing);
  });
  test('CSV and TSV handle currency, quotes, status and invalid dates', () {
    final plan = parseStatement(
      '微信支付账单\r\n交易时间,交易对方,收/支,金额(元),当前状态\r\n2026-12-11 12:20:00,"咖啡,面包",支出,"¥1,002.50",支付成功\r\n2026-12-11,工资,收入,10000,交易成功\n2026-02-31,无效,收入,1,交易成功\n2026-12-11,其他,支出,1,交易关闭',
    );
    expect(plan.rows.map((b) => b.cents), [-100250, 1000000]);
    expect(plan.rows.first.note, '咖啡,面包');
    expect(plan.skipped.length, 2);
    expect(
      parseStatement('日期\t金额\t备注\n2026/12/15\t-23.09\t公交').rows.single.cents,
      -2309,
    );
    expect(() => parseStatement('无关文件'), throwsFormatException);
  });
  test('receipt prefers actual payment over balance and discount', () {
    final parsed = receipt(
      '支付成功\n咖啡店\n余额  ¥1,000.00\n优惠 ¥10\n实付 ￥28.50\n2026年12月10日',
    );
    expect(parsed.cents, 2850);
    expect(parsed.date, DateTime(2026, 12, 10));
    expect(parsed.note, '咖啡店');
    expect(receipt('2026-12-15 12:00\n订单号 123456').cents, isNull);
  });
  test(
    'encrypted backup roundtrip, wrong password and tamper rejection',
    () async {
      const pass = 'demo ledger test 2026';
      final vault = await Vault.create(pass);
      final date = DateTime(2026, 12, 15);
      final service = Position(FinanceKind.subscription, '月费', 1200, date);
      final account = Position(FinanceKind.asset, '现金', 2000, date);
      final receipt = Bill(date, '其他', -1200, 'sample entry');
      final b = Book([receipt], {'2026-12': 5000}, [service, account]).settle(
        service,
        date: date,
        amount: 1200,
        account: account,
        receipt: receipt,
      );
      final encoded = await vault.seal(b);
      expect(encoded, isNot(contains('sample entry')));
      expect(await vault.seal(b), isNot(encoded));
      final decoded = (await Vault.open(encoded, pass)).$2;
      expect(decoded.items.single.note, 'sample entry');
      expect(decoded.budgets, b.budgets);
      final recovered = Book([], {}).mergeBackup(decoded);
      expect(recovered.netWorth, 800);
      expect(recovered.linked(receipt.id), isTrue);
      final reversed = recovered.reverse(recovered.history.single);
      expect(reversed.netWorth, 2000);
      expect(reversed.items.single.id, receipt.id);
      expect(reversed.linked(receipt.id), isFalse);
      await expectLater(
        Vault.open(encoded, 'wrong-password'),
        throwsA(anything),
      );
      final changed = encoded.replaceRange(
        50,
        51,
        encoded[50] == 'A' ? 'B' : 'A',
      );
      await expectLater(Vault.open(changed, pass), throwsA(anything));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  testWidgets('review excludes duplicates and leaves current budget intact', (
    tester,
  ) async {
    final date = DateTime(2026, 12, 15);
    final first = Bill(date, '餐饮', -1200, '午餐');
    final current = Book([first], {'2026-12': 30000});
    Book? result;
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
                      data: current,
                      plan: ImportPlan([
                        first,
                        Bill(date, '餐饮', -1200, '重复'),
                        Bill(date, '交通', -200, '公交'),
                      ], []),
                      budgets: const {'2026-12': 40000, '2027-01': 70000},
                    ),
                  ),
                );
              },
              child: const Text('测试'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('测试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认导入 1 笔'));
    await tester.pumpAndSettle();
    expect(result!.items.length, 2);
    expect(result!.budgets, {'2026-12': 30000, '2027-01': 70000});
  });
}
