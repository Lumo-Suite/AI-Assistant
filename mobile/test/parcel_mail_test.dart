import 'dart:convert';

import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/inbox_page.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/life_history.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/parcel_mail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  InboxMessage msg(int n) => InboxMessage(
    '1:$n',
    'store@example.invalid',
    '物流更新',
    '运单',
    DateTime(2026, 12, n),
  );
  const first = '运单号：SF123456789\n物流状态：已发货';
  const last = 'Tracking number: sf123456789\nDelivery status: Delivered';
  test('private mailbox-scoped history refuses duplicate, ambiguous and stale mail', () {
    final shipped = ParcelUpdate.parse('a', msg(1), first);
    final received = ParcelUpdate.parse('a', msg(3), last);
    expect(shipped.id, received.id);
    expect(shipped.id, isNot(ParcelUpdate.parse('b', msg(1), first).id));
    final saved = Memory.decode(jsonDecode(jsonEncode(shipped.merge(null))));
    expect(saved.allowed, isFalse);
    expect(() => shipped.merge(saved), throwsFormatException);
    expect(
      () => received.merge(saved.change(archived: true)),
      throwsFormatException,
    );
    final updated = received.merge(saved);
    expect(updated.activities.map((e) => e.kind), [
      ActivityKind.ship,
      ActivityKind.delivered,
    ]);
    expect(
      () => ParcelUpdate.parse('a', msg(4), first).merge(updated),
      throwsFormatException,
    );
    for (final body in [
      '$first\n$last',
      '$first\n快递单号：SF123456788',
      '未签收',
      'Tracking number: SF123456789\nDelivery status: Not delivered',
    ]) {
      expect(
        () => ParcelUpdate.parse('a', msg(2), body),
        throwsFormatException,
      );
    }
  });
  testWidgets('phone parcel preview can cancel, save and deduplicate', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = TestStore();
    final p = MailProgress(('test.invalid', 'local@example.invalid', 'unused'));
    p.inbox.setEnabled(true);
    p.inbox.refresh([msg(1)]);
    await t.pumpWidget(
      MaterialApp(
        home: InboxPage(
          accounts: [(id: 1, progress: p)],
          trips: store,
          readOriginal: (_, _) async => first,
        ),
      ),
    );
    Future<void> tap(String text) async {
      final f = find.text(text);
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap('物流更新');
    await tap('从原文登记物流');
    expect(find.textContaining('SF123456789'), findsOneWidget);
    await tap('取消');
    expect(store.rows, isEmpty);
    await tap('从原文登记物流');
    await tap('确认登记');
    expect(store.rows.single.activities.single.kind, ActivityKind.ship);
    await tap('从原文登记物流');
    expect(find.text('这条物流通知已登记'), findsOneWidget);
    expect(store.rows.single.activities, hasLength(1));
  });
}
