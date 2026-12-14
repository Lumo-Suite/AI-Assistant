import 'dart:convert';

import 'package:ai_assistant/ledger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  final date = DateTime(2026, 1, 31);
  final service = Position(FinanceKind.subscription, '音乐', 1200, date);
  final wallet = Position(FinanceKind.asset, '现金', 2000, date);
  final card = Position(FinanceKind.card, '账单', 4000, date);
  final initial = Book([], {}, [service, wallet, card]);
  final paid = initial.settle(
    service,
    date: date,
    amount: 1200,
    account: wallet,
  );

  test('renewal and card payments respect balances and undo dependencies', () {
    final cash = paid.positions[1];
    expect(cash.cents, 800);
    expect(paid.positions.first.date, DateTime(2026, 2, 28));
    expect(
      () => paid.settle(card, date: date, amount: 900, account: cash),
      throwsFormatException,
    );
    final next = paid.settle(card, date: date, amount: 800, account: cash);
    expect(next.netWorth, paid.netWorth);
    expect(next.items, hasLength(1));
    expect(() => next.reverse(next.history.last), throwsFormatException);
    final restored = Book.decode(jsonEncode(next));
    final back = restored.reverse(restored.history.first);
    expect(jsonEncode(back.reverse(back.history.first)), jsonEncode(initial));
    final unrelated = paid.settle(card, date: date, amount: 100);
    expect(
      unrelated.reverse(unrelated.history.last).history.single.before.id,
      card.id,
    );
    final changed = paid.replacePosition(cash.change(balance: 1300));
    expect(
      () => changed.reverse(changed.history.single),
      throwsFormatException,
    );
  });

  test('an imported receipt links only once and survives undo', () {
    final bill = Bill(date, '其他', -1200, '会员');
    final source = initial.put(bill);
    expect(
      () => source.settle(service, date: date, amount: 1200),
      throwsFormatException,
    );
    final linked = source.settle(
      service,
      date: date,
      amount: 1200,
      receipt: bill,
    );
    expect(linked.matches(date, 1200), isEmpty);
    expect(() => linked.remove(bill), throwsFormatException);
    expect(() => linked.put(bill), throwsFormatException);
    expect(linked.reverse(linked.history.single).items.single, bill);
    final copy = jsonDecode(jsonEncode(linked));
    copy['items'].clear();
    expect(() => Book.decode(jsonEncode(copy)), throwsFormatException);
  });

  test('merge is idempotent and keeps unrelated rows during conflicts', () {
    final other = Bill(date, '交通', -1200, '地铁');
    final backup = paid.put(other).copy(budgets: {'2026-01': 10000});
    final restored = Book([], {}).mergeBackup(Book.decode(jsonEncode(backup)));
    expect(restored.items, hasLength(2));
    expect(restored.history, hasLength(1));
    expect(BackupMerge(restored, backup).added, 0);
    expect(restored.reverse(restored.history.single).items.single.id, other.id);
    final merge = BackupMerge(Book([], {'2026-01': 20000}, [wallet]), backup);
    expect(merge.conflicts, hasLength(2));
    expect(merge.result.budgets.values.single, 20000);
    expect(merge.result.history, isEmpty);
    expect(merge.result.positions.map((p) => p.id), [wallet.id, card.id]);
    expect(merge.result.items.single, other);
    expect(merge.skipped, 5);
  });

  testWidgets('review includes history and blocks a second merge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: BackupReview(
          merge: BackupMerge(Book([], {}), paid),
          locked: false,
        ),
      ),
    );
    expect(find.text('付款历史'), findsOneWidget);
    expect(find.text('确认合并 5 项'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: BackupReview(merge: BackupMerge(paid, paid), locked: true),
      ),
    );
    expect(find.text('没有可合并的记录'), findsOneWidget);
  });

  testWidgets('budget edit, reload and undo from linked expense', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final storage = SharedPreferencesAsync();
    const key = 'personal.ledger.v1';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final book = initial.settle(
      service,
      date: today,
      amount: 1200,
      account: wallet,
    );
    await storage.setString(key, jsonEncode(book));
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    const app = MaterialApp(home: LedgerPage(query: ''));
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tap(find.text('设置月预算'));
    await tester.enterText(find.byType(TextField), '100');
    await tap(find.text('保存'));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    final linked = find.textContaining('已关联续费');
    await tester.scrollUntilVisible(linked, 120);
    await tap(linked);
    await tap(find.byTooltip('撤销付款'));
    await tap(find.text('确认撤销'));
    final result = Book.decode((await storage.getString(key))!);
    expect(result.history, isEmpty);
    expect(result.items, isEmpty);
    expect(result.budgets.values.single, 10000);
    expect(result.netWorth, initial.netWorth);
  });
}
