import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/money_plan.dart';
import 'package:ai_assistant/portfolio.dart';
import 'package:ai_assistant/portfolio_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2024, 1, 31);
  Loan mortgage({int extra = 0, int when = 0}) => Loan(
    name: '房贷',
    kind: Product.mortgage,
    date: date,
    principal: 10000000,
    months: 360,
    annual: 600,
    extra: extra,
    when: when,
  );
  test('30 year mortgage amortizes exactly to zero and handles leap days', () {
    final l = mortgage();
    expect(l.payment, 59955);
    expect(l.schedule.first.interest, 50000);
    expect(l.schedule.first.principal, 9955);
    expect(l.schedule[1].date, DateTime(2024, 2, 29));
    expect(l.schedule[2].date, DateTime(2024, 3, 31));
    expect(l.schedule.last.balance, 0);
    final early = mortgage(extra: 1000000, when: 24);
    expect(early.schedule.length, lessThan(360));
    expect(early.saved, l.interest - early.interest);
    expect(early.saved, greaterThan(0));
    for (final loan in [l, early]) {
      expect(
        loan.schedule.fold<int>(0, (n, r) => n + r.principal + r.extra),
        loan.principal,
      );
    }
    expect(() => mortgage(extra: 10000000, when: 24), throwsFormatException);
  });
  test('zero rate, final payment and fractional holdings survive restore', () {
    final l = Loan(
      name: '免息',
      kind: Product.instalment,
      date: date,
      principal: 10000,
      months: 3,
      annual: 0,
    );
    expect(l.schedule.map((r) => r.principal), [3333, 3333, 3334]);
    expect(l.interest, 0);
    final h = Holding(
      name: '基金',
      kind: Product.fund,
      date: DateTime(2026, 1, 1, 10, 30),
      quantity: millionths('1000.5'),
      cost: 100000,
      price: millionths('1.2345'),
      source: '收盘',
    );
    expect(h.value, 123512);
    expect(h.gain, 23512);
    final b = Book([], {}).copy(contracts: [l, h]);
    final restored = Book.decode(jsonEncode(b));
    expect((restored.contracts.last as Holding).date, h.date);
    expect(BackupMerge(Book([], {}), restored).contractCount, 2);
    expect(BackupMerge(b, restored).added, 0);
  });
  testWidgets('phone opens monthly schedule', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: PortfolioPage(data: [mortgage()], save: (_) async => true),
      ),
    );
    await t.tap(find.text('贷款试算'));
    await t.pumpAndSettle();
    await t.tap(find.text('摊还表'));
    await t.pumpAndSettle();
    expect(find.textContaining('2024-02-29'), findsOneWidget);
    expect(find.textContaining('本金 ¥99.55'), findsOneWidget);
  });
}
