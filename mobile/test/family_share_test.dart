import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/family_page.dart';
import 'package:ai_assistant/family_share.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const month = '2026-12';
  final date = DateTime(2026, 12, 10);
  final row = Bill(
    date,
    '健康',
    -500,
    '备注',
    reference: 'secret',
    refunds: [Refund(90, date, arrived: true)],
  );
  final book = Book([row, Bill(date, '其他', -9999, '个人')], {}).copy(
    households: {
      month: Household(['甲', '乙'], 10000, {row.id: '甲'}),
    },
  );
  late DeviceKey owner, member;
  setUp(() async {
    owner = await DeviceKey.create();
    member = await DeviceKey.create();
  });
  FamilyGrant grant(FamilyRole role) =>
      FamilyGrant.issue(book, month, '乙', member.public, role);
  Future<FamilyView> view(FamilyGrant g) async =>
      FamilyView.open(member, await g.invite(owner, book));
  test(
    'invite discloses only shared net amounts and labels, bound to recipient',
    () async {
      final g = grant(FamilyRole.reader);
      final packet = await g.invite(owner, book);
      final opened = await FamilyView.open(member, packet);
      expect(opened.expenses, [(day: '2026-12-10', amount: 410, payer: '甲')]);
      final box = SecretBox.fromConcatenation(
        base64Decode(jsonDecode(utf8.decode(packet))['box']),
        nonceLength: 12,
        macLength: 16,
      );
      final clear = utf8.decode(
        await AesGcm.with256bits().decrypt(
          box,
          secretKey: await member.derive(owner.public, purpose: 'family'),
          aad: utf8.encode(
            jsonEncode(['family-v1', 'invite', owner.public, member.public]),
          ),
        ),
      );
      expect(jsonDecode(clear), {
        'grant': g.toJson(),
        'data': {
          'month': month,
          'members': ['甲', '乙'],
          'budget': 10000,
          'expenses': [
            ['2026-12-10', 410, '甲'],
          ],
        },
      });
      await expectLater(
        FamilyView.open(await DeviceKey.create(), packet),
        throwsA(anything),
      );
      expect(
        () => opened.reply(member, day: '2026-12-01', amount: 1),
        throwsFormatException,
      );
    },
  );
  test(
    'owner enforces stored role even if member changes their local copy',
    () async {
      for (final role in [FamilyRole.reader, FamilyRole.editor]) {
        final g = grant(role);
        final forged = FamilyGrant.decode({...g.toJson(), 'role': 'manager'});
        final reply = await (await view(forged)).reply(member, budget: 20000);
        await expectLater(g.review(owner, book, reply), throwsFormatException);
      }
    },
  );
  test(
    'editor expense binds payer, rejects stale invitations and wrong months',
    () async {
      final g = grant(FamilyRole.editor);
      final opened = await view(g);
      for (final day in ['2026-11-30', '2026-12-32']) {
        expect(
          () => opened.reply(member, day: day, amount: 1),
          throwsFormatException,
        );
      }
      final reply = await opened.reply(member, day: '2026-12-31', amount: 249);
      final change = await g.review(owner, book, reply);
      final next = Book.decode(jsonEncode(change.apply(book)));
      expect(next.households[month]!.amounts(next.items)['乙']!.paid, 249);
      expect(next.items, hasLength(3));
      await expectLater(g.review(owner, next, reply), throwsFormatException);
      await expectLater(
        grant(FamilyRole.editor).review(owner, book, reply),
        throwsFormatException,
      );
    },
  );
  testWidgets(
    'small phone reader cannot submit, manager proposes budget without a new bill',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final manager = grant(FamilyRole.manager);
      final reader = await view(grant(FamilyRole.reader));
      final managed = await view(manager);
      Uint8List? packet;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  packet = await Navigator.push<Uint8List>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) =>
                          SharedMonth(view: managed, device: member),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '123.45');
      final export = find.text('生成回传文件');
      await t.ensureVisible(export);
      await t.pumpAndSettle();
      await t.tap(export);
      await t.pumpAndSettle();
      final next = (await manager.review(owner, book, packet!)).apply(book);
      expect(next.households[month]!.budget, 12345);
      expect(next.items, book.items);
      await t.pumpWidget(
        MaterialApp(
          home: SharedMonth(view: reader, device: member),
        ),
      );
      await t.pumpAndSettle();
      expect(export, findsNothing);
      expect(find.text('¥4.10'), findsOneWidget);
    },
  );
}
