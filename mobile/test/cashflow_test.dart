import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/cashflow.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('monthly account cash flow posts refunds on arrival and includes transfer fee once', () {
    final d = DateTime(2026, 12, 17);
    final a = Position(FinanceKind.asset, '钱包', 10000, d);
    final b = Position(FinanceKind.asset, '银行', 10000, d);
    final bill = Bill(d, '购物', -500, '购物', accountId: a.id);
    final original = Book([], {}, [a, b]).put(bill);
    final book = original
        .transfer(original.positions.first, b, 1000, d, fee: 10)
        .refund(bill, [Refund(300, DateTime(2027), arrived: true)]);
    final dec = AccountMonth(book, book.positions.first, d);
    final jan = AccountMonth(book, book.positions.first, DateTime(2027));
    expect(dec.opening, 10000);
    expect(dec.outflow, 1510);
    expect(dec.closing, jan.opening);
    expect(jan.inflow, 300);
    expect(jan.closing, 8790);
    expect(AccountMonth(book, book.positions.last, d).inflow, 1000);
  });
  test('income and expenses reconcile across edits, account moves, refund and backup', () {
    final d = DateTime(2026, 12, 17);
    final one = Position(FinanceKind.asset, '现金', 10000, d);
    final two = Position(FinanceKind.asset, '银行', 20000, d);
    final salary = Bill(d, '工资', 5000, '工资', accountId: one.id);
    final expense = Bill(d, '餐饮', -300, '早餐', accountId: one.id);
    final first = Book([], {}, [one, two]).put(salary).put(expense);
    expect(first.positions.first.cents, 14700);
    final moved = Bill(d, '餐饮', -400, '早餐', id: expense.id, accountId: two.id);
    final next = first.put(moved);
    expect(next.positions.map((p) => p.cents), [15000, 19600]);
    final refunded = next.refund(moved, [Refund(150, d, arrived: true)]);
    final restored = Book(
      [],
      {},
    ).mergeBackup(Book.decode(jsonEncode(refunded)));
    expect(restored.positions.last.cents, 19750);
    expect(restored.remove(salary).positions.first.cents, 10000);
    expect(
      () => first.put(Bill(d, '其他', -30000, '', accountId: two.id)),
      throwsFormatException,
    );
  });
  test(
    'pending, partial and full refunds preserve original purchase and undo',
    () {
      final date = DateTime(2026, 12, 17);
      final b = Bill(date, '购物', -10000, '商品');
      final book = Book([b], {'2026-12': 12000});
      final pending = book.refund(b, [Refund(3000, date)]);
      expect(Totals(pending.items).spent, 10000);
      expect(pending.items.single.remaining, 7000);
      expect(() => pending.remove(b), throwsFormatException);
      expect(
        () => book.refund(b, [Refund(3000, date), Refund(7001, date)]),
        throwsFormatException,
      );
      expect(
        () => book.refund(b, [Refund(200, DateTime(2026, 12, 16))]),
        throwsFormatException,
      );
      final received = Refund(3000, DateTime(2027), arrived: true);
      final partial = Book.decode(jsonEncode(book.refund(b, [received])));
      expect(Totals(partial.month(date)).spent, 7000);
      expect(Totals(partial.items).received, 0);
      final complete = partial.refund(partial.items.single, [
        received,
        Refund(7000, date, arrived: true),
      ]);
      expect(Totals(complete.items).categories, isEmpty);
      expect(complete.items.single.cents, -10000);
      expect(complete.items.single.netCents, 0);
      expect(
        jsonEncode(complete.refund(complete.items.single, [])),
        jsonEncode(book),
      );
    },
  );
  final date = DateTime(2028, 1, 31);
  final a = Position(FinanceKind.asset, '钱包', 10000, date);
  final b = Position(FinanceKind.asset, '银行', 1000, date);
  final initial = Book([], {}, [a, b]);
  test('transfer only spends fee and survives backup and undo', () {
    final moved = initial.transfer(a, b, 5000, date, fee: 10);
    final copy = Book([], {}).mergeBackup(Book.decode(jsonEncode(moved)));
    expect(copy.netWorth, 10990);
    expect(copy.positions.first.cents, 4990);
    expect(copy.positions.last.cents, 6000);
    expect(Totals(copy.items).spent, 10);
    expect(jsonEncode(copy.reverse(copy.history.single)), jsonEncode(initial));
    expect(initial.transfer(a, b, 5000, date).items, isEmpty);
    expect(() => initial.transfer(a, a, 100, date), throwsFormatException);
    expect(
      () => initial.transfer(a, b, 9999, date, fee: 2),
      throwsFormatException,
    );
    expect(
      () => copy
          .replacePosition(copy.positions.last.change(balance: 123))
          .reverse(copy.history.single),
      throwsFormatException,
    );
  });
  test(
    'forecast includes past due remainder, leap February and recurring fees',
    () {
      final book = initial.copy(
        positions: [
          a,
          b,
          Position(FinanceKind.subscription, '月费', 3000, date),
          Position(FinanceKind.subscription, '暂停', 500, date, paused: true),
          Position(
            FinanceKind.card,
            '卡',
            6500,
            DateTime(2028, 1, 1),
            paid: 1000,
          ),
        ],
      );
      final f = Forecast(book, date, 30);
      expect(f.closing, -500);
      expect(f.gap, DateTime(2028, 2, 29));
      expect(Forecast(book, date, 90).events.last.date, DateTime(2028, 3, 31));
    },
  );
}
