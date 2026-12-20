import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/sync_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DeviceKey a, b;
  final date = DateTime(2026, 1, 1);
  Book book(int n) =>
      Book([Bill(date, '购物', -n, 'private note', id: 'item')], {});
  final empty = Book([], {});
  setUpAll(() async {
    final devices = [await DeviceKey.create(), await DeviceKey.create()]
      ..sort((x, y) => x.public.compareTo(y.public));
    a = devices.first;
    b = devices.last;
  });
  test('two peers alternate, preserve both offline changes as explicit conflicts and propagate deletion', () async {
    expect(a.fingerprint(b.public), b.fingerprint(a.public));
    final first = await Channel(b.public).send(a, book(100));
    expect(first.sent, isNot(contains('private note')));
    final review = await Channel(a.public)
        .receive(b, empty, utf8.encode(first.sent!));
    final same = review.merge({'item:item': true});
    expect(same.items.single.cents, -100);
    final second = await review.next.send(b, book(200));
    final conflict = await first.receive(
      a,
      book(300),
      utf8.encode(second.sent!),
    );
    expect(conflict.rows.single.conflict, isTrue);
    expect(() => conflict.merge({}), throwsFormatException);
    expect(conflict.merge({'item:item': false}).items.single.cents, -300);
    expect(conflict.merge({'item:item': true}).items.single.cents, -200);
    final third = await conflict.next.send(a, empty);
    final deleted = await second.receive(
      b,
      book(200),
      utf8.encode(third.sent!),
    );
    expect(deleted.rows.single.remote, isNull);
    expect(() => deleted.merge({}), throwsFormatException);
    expect(deleted.merge({'item:item': true}).items, isEmpty);
    final fourth = await deleted.next.send(b, empty);
    expect(
      (await third.receive(a, empty, utf8.encode(fourth.sent!))).rows,
      isEmpty,
    );
    await expectLater(
      deleted.next.receive(b, empty, utf8.encode(third.sent!)),
      throwsFormatException,
    );
  });
  test('recipient scope, tamper rejection, independent offline additions, and linked groups', () async {
    final other = await DeviceKey.create();
    final data = Book(
      [Bill(date, '购物', -500, 'secret', accountId: 'cash')],
      {'2026-01': 7000},
      [Position(FinanceKind.asset, '现金', 1234, date, id: 'cash')],
    );
    final first = await Channel(b.public).send(a, data);
    final file = utf8.encode(first.sent!);
    await expectLater(
      Channel(a.public).receive(other, empty, file),
      throwsFormatException,
    );
    final packet = jsonDecode(first.sent!);
    final bytes = base64Decode(packet['box']);
    bytes[15] ^= 1;
    packet['box'] = base64Encode(bytes);
    await expectLater(
      Channel(a.public).receive(b, empty, utf8.encode(jsonEncode(packet))),
      throwsA(anything),
    );
    final r = await Channel(a.public).receive(b, book(100), file);
    final merged = r.merge({for (final row in r.rows) row.name: true});
    expect(merged.items, hasLength(2));
    expect(merged.netWorth, 1234);
    expect(merged.budgets['2026-01'], 7000);
    expect(r.rows, hasLength(2));
  });
  testWidgets(
    'linking and unlinking keep the amount and account decision together',
    (t) async {
      Book version(bool linked, int cents) => Book(
        [
          Bill(
            date,
            '购物',
            -cents,
            '同一笔',
            id: 'item',
            accountId: linked ? 'cash' : null,
          ),
        ],
        {},
        [
          Position(
            FinanceKind.asset,
            '现金',
            linked ? 5000 - cents : 5000,
            date,
            id: 'cash',
          ),
        ],
      );
      for (final linked in [true, false]) {
        final old = version(linked, 100);
        final here = version(linked, 200);
        final there = version(!linked, 300);
        final first = await Channel(b.public).send(a, old);
        final initial = await Channel(a.public)
            .receive(b, old, utf8.encode(first.sent!));
        final second = await initial.next.send(b, there);
        final review = await first.receive(a, here, utf8.encode(second.sent!));
        expect(review.moved, {'item:item'});
        expect(review.rows.any((row) => row.conflict), isTrue);
        for (final useRemote in [true, false]) {
          expect(
            () =>
                review.merge({'accounts': useRemote, 'item:item': !useRemote}),
            throwsFormatException,
          );
          final chosen = review.merge({
            'accounts': useRemote,
            'item:item': useRemote,
          });
          expect(jsonEncode(chosen), jsonEncode(useRemote ? there : here));
        }
        await t.pumpWidget(
          MaterialApp(
            home: DeltaPage(key: UniqueKey(), review: review),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('确认同步 · 0/2'), findsOneWidget);
        expect(find.text('保留本机'), findsOneWidget);
        expect(find.text('随账户及关联资料一起确认'), findsOneWidget);
        await t.tap(find.text('保留本机'));
        await t.pumpAndSettle();
        expect(find.text('确认同步 · 2/2'), findsOneWidget);
      }
    },
  );
  test('invalid records are rejected before constructing a preview', () async {
    for (final invalid in [
      Book([], {'购物': 300}),
      Book([Bill(date, '购物', -500, '无账户', accountId: 'missing')], {}),
    ]) {
      final packet = await Channel(b.public).send(a, invalid);
      await expectLater(
        Channel(a.public).receive(b, empty, utf8.encode(packet.sent!)),
        throwsFormatException,
      );
    }
  });
  testWidgets('removing a refund is visible and requires a decision', (
    t,
  ) async {
    final old = Book([
      book(200).items.single.withRefunds([Refund(100, date, arrived: true)]),
    ], {});
    final first = await Channel(b.public).send(a, old);
    final initial = await Channel(a.public)
        .receive(b, old, utf8.encode(first.sent!));
    final second = await initial.next.send(b, book(200));
    final review = await first.receive(a, old, utf8.encode(second.sent!));
    await t.pumpWidget(MaterialApp(home: DeltaPage(review: review)));
    expect(find.text('退款移除'), findsOneWidget);
    expect(find.textContaining('退款 ¥1.00 · 2026-01-01 · 已到账'), findsOneWidget);
    expect(find.text('确认同步 · 0/1'), findsOneWidget);
    await t.tap(find.text('保留本机'));
    await t.pumpAndSettle();
    expect(find.text('确认同步 · 1/1'), findsOneWidget);
  });
  testWidgets(
    'linked changes expose deletions and amounts before choosing the group',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final cash = Position(FinanceKind.asset, '现金', 2000, date, id: 'cash');
      final stable = Position(
        FinanceKind.asset,
        '未变化账户',
        4000,
        date,
        id: 'stable',
      );
      final old = Book(
        [Bill(date, '购物', -500, '面包', id: 'bread', accountId: 'cash')],
        {},
        [cash, stable],
      );
      final changed = Book([], {}, [cash.change(balance: 2500), stable]);
      final first = await Channel(b.public).send(a, old);
      final initial = await Channel(a.public)
          .receive(b, old, utf8.encode(first.sent!));
      final second = await initial.next.send(b, changed);
      final review = await first.receive(a, old, utf8.encode(second.sent!));
      expect(review.rows.single.conflict, isFalse);
      expect(review.merge({'accounts': false}).items.single.note, '面包');
      expect(review.merge({'accounts': true}).items, isEmpty);
      await t.pumpWidget(MaterialApp(home: DeltaPage(review: review)));
      expect(find.text('确认同步 · 0/1'), findsOneWidget);
      await t.tap(find.text('删除 1 · 变更 1 · 新增 0'));
      await t.pumpAndSettle();
      expect(find.text('关联流水 · 删除'), findsOneWidget);
      expect(find.textContaining('面包 · ¥-5.00'), findsOneWidget);
      expect(find.textContaining('现金 · ¥20.00'), findsOneWidget);
      expect(find.textContaining('现金 · ¥25.00'), findsOneWidget);
      expect(find.textContaining('未变化账户'), findsNothing);
      await t.tap(find.text('关联流水 · 删除'));
      await t.pumpAndSettle();
      expect(find.textContaining('"bread"'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('确认同步 · 0/1'), findsOneWidget);
      await t.ensureVisible(find.text('采用对方'));
      await t.tap(find.text('采用对方'));
      await t.pumpAndSettle();
      expect(find.text('确认同步 · 1/1'), findsOneWidget);
    },
  );
  testWidgets(
    'a small phone cannot confirm before choosing a conflicting amount',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final row = DeltaRow(
        'item:item',
        book(100).items.single.toJson(),
        book(150).items.single.toJson(),
        true,
      );
      final review = DeltaReview(ledgerFields(book(100)), [
        row,
      ], Channel(b.public));
      await t.pumpWidget(MaterialApp(home: DeltaPage(review: review)));
      expect(find.text('流水 · 冲突'), findsOneWidget);
      expect(find.text('确认同步 · 0/1'), findsOneWidget);
      expect(find.textContaining('确认后'), findsNothing);
      await t.tap(find.text('保留本机'));
      await t.pumpAndSettle();
      expect(find.text('确认同步 · 1/1'), findsOneWidget);
      expect(find.text('确认后保留本机 · ¥-1.00'), findsOneWidget);
      await t.tap(find.text('采用对方'));
      await t.pumpAndSettle();
      expect(find.text('确认后采用对方 · ¥-1.50'), findsOneWidget);
      expect(find.textContaining('确认后保留本机'), findsNothing);
    },
  );
  test(
    'deletion versus edit shows the selected outcome and only arrived refunds',
    () {
      final edited = jsonDecode(
        jsonEncode(
          book(500).items.single.withRefunds([
            Refund(100, date, arrived: true),
            Refund(200, date, arrived: false),
          ]),
        ),
      );
      final restore = DeltaRow('item:item', null, edited, true);
      expect(restore.billOutcome(false), '确认后保留本机删除状态');
      expect(restore.billOutcome(true), '确认后恢复流水 · ¥-5.00 · 退款后净额 ¥-4.00');
      final remove = DeltaRow('item:item', edited, null, true);
      expect(remove.billOutcome(true), '确认后删除本机流水');
      expect(remove.billOutcome(false), '确认后保留本机 · ¥-5.00 · 退款后净额 ¥-4.00');
    },
  );
}
