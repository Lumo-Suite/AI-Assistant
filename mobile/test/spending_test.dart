import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/spending.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2027, 1, 18);
  final a = Bill(today, '餐饮', -1100, '小店');
  final b = Bill(today, '餐饮', -1100, '小店 · 午餐');
  final cash = Book([
    a,
    b,
    Bill(today, '工资', 1100, '小店'),
    Bill(DateTime(2027, 1, 19), '餐饮', -20000, '未来'),
    for (final i in [1, 2, 3])
      Bill(DateTime(2026, 12, i), '餐饮', -i * 1000, '小吃'),
    Bill(today, '餐饮', -20000, '聚餐'),
    Bill(
      today,
      '餐饮',
      -20000,
      '取消',
      refunds: [Refund(19000, today, arrived: true)],
    ),
  ], {});
  test('six months, historical median, partial refund and future cutoff', () {
    final summary = Spending(cash, today, today);
    expect(summary.totals.keys.first, '2026-08');
    expect(summary.totals['2026-12'], 6000);
    expect(summary.totals['2027-01'], 23200);
    expect(summary.findings, hasLength(2));
    expect(summary.findings.first.bills, [a, b]);
    expect(summary.findings.last.reason, contains('20.00'));
    expect(
      Spending(Book([a, b], {}), today, today).findings.single.key,
      summary.findings.first.key,
    );
  });
  test('compare same-period renewal and explicitly logged usage only', () {
    final p = Position(
      FinanceKind.subscription,
      '音乐',
      1000,
      DateTime(2026, 12, 16),
    );
    final paid = Book([], {}, [p]).settle(p, date: p.date, amount: 1000);
    final current = paid.positions.single.change(balance: 1300);
    final book = paid.replacePosition(current);
    expect(Spending(book, today, today).findings.single.title, contains('涨价'));
    final idle = book.copy(lastUsed: {p.id: DateTime(2026, 12, 19)});
    expect(Spending(idle, today, today).findings.last.reason, contains('30 天'));
    expect(
      Spending(
        idle.replacePosition(current.change(paused: true)),
        today,
        today,
      ).findings,
      isEmpty,
    );
    expect(
      Spending(
        book.replacePosition(
          Position(p.kind, p.name, 1300, today, id: p.id, period: 3),
        ),
        today,
        today,
      ).findings,
      isEmpty,
    );
    final backup = Book.decode(
      jsonEncode(idle.copy(reviews: {'one': FindingStatus.normal})),
    );
    final merge = BackupMerge(book, backup);
    expect(merge.added, 2);
    expect(merge.result.lastUsed, idle.lastUsed);
    expect(BackupMerge(merge.result, backup).added, 0);
    expect(
      BackupMerge(
        backup,
        backup.copy(reviews: {'one': FindingStatus.confirmed}),
      ).skipped,
      1,
    );
    expect(backup.replacePosition(current, remove: true).lastUsed, isEmpty);
  });
  testWidgets('phone confirmation survives reload and can be reverted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Book result = Book([a, b], {});
    await tester.pumpWidget(
      MaterialApp(
        home: SpendingPage(
          data: result,
          month: today,
          save: (next) async {
            result = Book.decode(jsonEncode(next));
            return true;
          },
        ),
      ),
    );
    Future<void> tap(String text) async {
      final f = find.text(text).last;
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap('疑似重复扣款 · 小店');
    await tap('已确认异常');
    expect(result.reviews.values.single, FindingStatus.confirmed);
    await tap('待核实');
    expect(result.reviews, isEmpty);
  });
}
