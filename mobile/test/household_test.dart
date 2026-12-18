import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/household_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2026, 12, 1), month = Book.key(DateTime(2026, 12));
  final row = Bill(date, '餐饮', -10000, '聚餐');
  final members = ['小青', '小红', '小林'];
  final family = Household(members, 20000, {row.id: members.first});
  final book = Book([row], {}).copy(households: {month: family});
  test('split conserves pennies, partial refund and removal guard', () {
    final amounts = family.amounts(book.items);
    expect(amounts.values.map((a) => a.share), [3334, 3333, 3333]);
    expect(amounts.values.fold<int>(0, (n, a) => n + a.paid - a.share), 0);
    expect(() => book.remove(row), throwsFormatException);
    expect(
      family.amounts(
        book.refund(row, [Refund(1000, date, arrived: true)]).items,
      )[members.first],
      (paid: 9000, share: 3000),
    );
    expect(() => Household(['A', 'A'], 100), throwsFormatException);
    expect(() => family.assign(row.id, '其他人'), throwsFormatException);
  });
  test('backup restores family with expense and rejects missing or conflicting dependencies', () {
    final restored = Book.decode(jsonEncode(book));
    expect(BackupMerge(book, restored).added, 0);
    final recovered = BackupMerge(Book([], {}), restored);
    expect(recovered.added, 2);
    expect(recovered.result.households[month]!.payers[row.id], members.first);
    expect(
      () => Book.decode(jsonEncode(book.copy(items: []))),
      throwsFormatException,
    );
    final existing = Book([Bill(date, '餐饮', -1250, '面', id: row.id)], {});
    expect(BackupMerge(existing, book).added, 0);
  });
  testWidgets('phone reassigns payer without duplicating expense', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Book result = book;
    await t.pumpWidget(
      MaterialApp(
        home: HouseholdPage(
          data: book,
          month: date,
          save: (next) async {
            result = next;
            return true;
          },
        ),
      ),
    );
    final f = find.byTooltip('指定付款人');
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckedPopupMenuItem<String>, '小林'));
    await t.pumpAndSettle();
    expect(result.items.single, row);
    expect(result.households[month]!.payers[row.id], '小林');
  });
}
