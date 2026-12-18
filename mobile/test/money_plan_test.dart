import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/money_page.dart';
import 'package:ai_assistant/money_plan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2026, 12, 15);
  MoneyPlan line(
    Currency c,
    String amount,
    String? rate, {
    PlanType type = PlanType.expense,
    String? id,
  }) => MoneyPlan(
    name: '东京',
    currency: c,
    type: type,
    date: date,
    amount: c.parse(amount),
    rate: rate == null ? null : millionths(rate),
    source: rate == null ? '' : '银行牌价',
    id: id,
  );
  test('historical rates, rounding and missing prices', () {
    final yen = line(Currency.jpy, '1000', '0.045125');
    final dollars = line(Currency.usd, '100.50', '7.25', type: PlanType.income);
    final missing = line(Currency.hkd, '21.20', null);
    expect(yen.cny, -4513);
    expect(dollars.cny, 72863);
    expect(line(Currency.cny, '99', null).cny, -9900);
    final totals = ExchangeTotals([yen, dollars, missing]);
    expect(totals.missing, 1);
    expect(totals.net, 68350);
    expect(totals.original[Currency.hkd], -2120);
    expect(() => Currency.jpy.parse('1.50'), throwsFormatException);
    expect(() => millionths('1.2345678'), throwsFormatException);
    expect(
      () => MoneyPlan(
        name: 'a',
        type: PlanType.expense,
        date: date,
        currency: Currency.usd,
        amount: 100,
        rate: 7000000,
      ),
      throwsFormatException,
    );
    expect(
      () => line(Currency.usd, '999999999', '999999'),
      throwsFormatException,
    );
  });
  test('goals stay separate, old data loads, restore and conflicts', () {
    final goal = MoneyPlan(
      name: '东京',
      type: PlanType.trip,
      date: date,
      currency: Currency.cny,
      amount: 1500000,
      saved: 1550000,
    );
    expect(goal.remaining, 0);
    final usd = line(Currency.usd, '100', '7.2');
    final previous = Book.decode('{"items":[],"budgets":{}}');
    final book = previous.copy(plans: [goal, usd]);
    final restored = Book.decode(jsonEncode(book));
    expect(restored.plans.last.source, '银行牌价');
    expect(ExchangeTotals(restored.plans).net, -72000);
    expect(BackupMerge(previous, restored).added, 2);
    expect(BackupMerge(book, restored).added, 0);
    expect(
      BackupMerge(
        book,
        previous.copy(plans: [line(Currency.usd, '110', '7.2', id: usd.id)]),
      ).conflicts,
      hasLength(1),
    );
    expect(
      () => Book.decode(jsonEncode(book.copy(plans: [goal, goal]))),
      throwsFormatException,
    );
  });
  testWidgets('small phone saves an unpriced payment then a savings goal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<MoneyPlan> values = [];
    await tester.pumpWidget(
      MaterialApp(
        home: MoneyPage(
          data: values,
          month: date,
          save: (next) async {
            values = next;
            return true;
          },
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('添加流水'));
    await tester.enterText(find.byType(TextFormField).at(0), '酒店');
    await tester.enterText(find.byType(TextFormField).at(1), '100');
    await tester.enterText(find.byType(TextFormField).at(2), '7.2');
    await tap(find.byType(DropdownButtonFormField<Currency>));
    await tap(find.text('JPY · 日元').last);
    await tap(find.text('保存'));
    expect(values.single.currency, Currency.jpy);
    expect(values.single.rate, isNull);
    expect(find.textContaining('缺少汇率'), findsOneWidget);
    await tap(find.text('储蓄目标'));
    await tap(find.byTooltip('新建目标'));
    await tester.enterText(find.byType(TextFormField).at(0), '备用金');
    await tester.enterText(find.byType(TextFormField).at(1), '10000');
    await tester.enterText(find.byType(TextFormField).at(2), '500');
    await tap(find.text('保存'));
    expect(values.first.remaining, 950000);
    await tap(find.byTooltip('删除'));
    await tap(find.text('确认删除'));
    expect(values.single.name, '酒店');
  });
}
