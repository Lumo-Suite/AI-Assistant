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
      await t.tap(find.text('保留本机'));
      await t.pumpAndSettle();
      expect(find.text('确认同步 · 1/1'), findsOneWidget);
    },
  );
}
