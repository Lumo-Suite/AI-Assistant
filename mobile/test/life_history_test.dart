import 'dart:convert';

import 'package:ai_assistant/activity_editor.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/life_history.dart';
import 'package:ai_assistant/memory_editor.dart';
import 'package:ai_assistant/purchase_terms.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final received = Activity(
    ActivityKind.delivered,
    DateTime(2024, 1, 31),
    '签收',
  );
  test(
    'shipping timeline handles inclusive days, leap months and invalid terms',
    () {
      final list = purchaseTerms(received, '7', '1', false);
      expect(list.first.due, DateTime(2024, 2, 7));
      expect(list.last.due, DateTime(2024, 2, 29));
      expect(
        purchaseTerms(received, '7', '', true).single.due,
        DateTime(2024, 2, 6),
      );
      expect(
        purchaseTerms(received, '', '13', false).single.due,
        DateTime(2025, 2, 28),
      );
      expect(
        () => purchaseTerms(received, '-1', '', true),
        throwsFormatException,
      );
      expect(
        () => purchaseTerms(received, '', '601', true),
        throwsFormatException,
      );
    },
  );
  testWidgets(
    'phone previews delivery deadlines and blocks duplicate reminders',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final deadlines = <Deadline>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  final value = await reviewPurchaseTerms(ctx, [
                    received,
                  ], deadlines);
                  if (value != null) deadlines.addAll(value);
                },
                child: const Text('计算'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('计算'));
      await t.enterText(find.byType(TextField).first, '7');
      await t.enterText(find.byType(TextField).last, '1');
      await t.pumpAndSettle();
      expect(find.text('退换截止 · 2024-02-07'), findsOneWidget);
      expect(find.text('保修到期 · 2024-02-29'), findsOneWidget);
      expect(deadlines, isEmpty);
      await tap(find.text('添加期限'));
      expect(deadlines, hasLength(2));
      await tap(find.text('计算'));
      await t.enterText(find.byType(TextField).first, '8');
      await t.pumpAndSettle();
      expect(find.text('已有同类待办，请编辑原期限'), findsOneWidget);
      await tap(find.text('取消'));
      expect(deadlines, hasLength(2));
    },
  );
  final date = DateTime(2026, 12, 18);
  final item = Memory(
    subject: Subject.purchase,
    title: '笔记本电脑',
    body: '保修',
    date: date,
  );
  Activity line(
    ActivityKind k,
    int amount, {
    String name = '商户 A',
    int offset = 0,
  }) => Activity(k, date.add(Duration(days: offset)), name, cents: amount);
  test(
    'latest prices per shop, drop and refund including out of order dates',
    () {
      final rows = [
        line(ActivityKind.quote, 89900, offset: 1),
        line(ActivityKind.quote, 99900),
        line(ActivityKind.quote, 79900, name: '商户 B'),
        line(ActivityKind.buy, 79900),
        line(ActivityKind.refund, 5000),
      ];
      final h = History(rows);
      expect(h.summary.first, contains('商户 B'));
      expect(h.drops.length, 1);
      expect(h.drops.values.single, 10000);
      expect(h.paid - h.refunded, 74900);
      expect(
        () => History([...rows, line(ActivityKind.refund, 75000)]),
        throwsFormatException,
      );
      expect(
        () => History([...rows, line(ActivityKind.refund, 1, offset: -1)]),
        throwsFormatException,
      );
      final restored = Memory.decode(
        jsonDecode(jsonEncode(item.change(activities: rows))),
      );
      expect(restored.activities.length, 5);
      expect(
        LibraryQuery('商户 B')
            .search(library(memories: [restored], entries: []))
            .single
            .memory,
        restored,
      );
      expect(
        library(memories: [restored.change(allowed: false)], entries: []),
        isEmpty,
      );
    },
  );
  test('utility reconciliation cannot exceed posted payments', () {
    final entries = [
      line(ActivityKind.rent, 300000),
      line(ActivityKind.broadband, 10000),
      line(ActivityKind.verification, 250000),
    ];
    expect(History(entries).outstanding, 60000);
    expect(
      () => History([...entries, line(ActivityKind.verification, 60001)]),
      throwsFormatException,
    );
    expect(
      () => Activity(ActivityKind.verification, date, '缴费'),
      throwsFormatException,
    );
  });
  test('legacy and linked balances are disjoint, including after reload', () {
    Activity payment(ActivityKind k, String id, int amount, {int offset = 0}) =>
        Activity(
          k,
          date.add(Duration(days: offset)),
          '凭证',
          cents: amount,
          paymentId: id,
        );
    final old = line(ActivityKind.rent, 300000);
    final wifi = payment(ActivityKind.broadband, 'wifi', 8000);
    final partial = payment(ActivityKind.verification, 'wifi', 5000);
    final entries = [
      old,
      line(ActivityKind.verification, 100000),
      wifi,
      partial,
      payment(ActivityKind.electricity, 'meter', 6000),
      payment(ActivityKind.water, 'water', 100),
      payment(ActivityKind.gas, 'gas', 200),
      payment(ActivityKind.property, 'property', 9000),
    ];
    final loaded = Memory.decode(
      jsonDecode(
        jsonEncode(item.change(subject: Subject.housing, activities: entries)),
      ),
    );
    final h = History(loaded.activities);
    expect(h.legacyBalance, 200000);
    expect(h.balances['wifi'], 3000);
    expect(h.outstanding, 218300);
    expect(
      History([...entries, payment(ActivityKind.verification, 'wifi', 3000)])
          .balances['wifi'],
      0,
    );
    for (final invalid in [
      [...entries, payment(ActivityKind.verification, 'wifi', 3001)],
      [...entries, line(ActivityKind.verification, 200001)],
      [...entries, wifi],
      [old, partial],
      [wifi, payment(ActivityKind.verification, 'wifi', 1, offset: -1)],
    ]) {
      expect(() => History(invalid), throwsFormatException);
    }
  });
  test('vehicle histories retain individual cost categories and dates', () {
    final record = item.change(
      subject: Subject.vehicle,
      activities: [
        for (final k in activitiesFor(Subject.vehicle)) line(k, 10000),
        line(ActivityKind.charge, 1599, offset: 1),
      ],
      deadlines: [Deadline('年检', date)],
    );
    final restored = Memory.decode(jsonDecode(jsonEncode(record)));
    final history = History(restored.activities);
    expect(history.costs, hasLength(5));
    expect(history.summary, contains('充电合计 ¥115.99'));
    expect(restored.deadlines.single.action, '年检');
    expect(restored.activities.last.date, DateTime(2026, 12, 19));
  });
  testWidgets(
    'narrow phone registers and reconciles the selected payment twice',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var rows = <Activity>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, refresh) => SingleChildScrollView(
                child: ActivityEditor(
                  subject: Subject.housing,
                  rows: rows,
                  onChanged: (items) => refresh(() => rows = items),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> fill(String name, String amount) async {
        final fields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        );
        await t.enterText(fields.first, name);
        await t.enterText(fields.last, amount);
        await tap(find.text('确认'));
      }

      await tap(find.text('添加记录'));
      await fill('一月租金', '3000');
      expect(rows.single.paymentId, isNotNull);
      await tap(find.text('历史记录 · 1'));
      await tap(find.byTooltip('核对本笔缴费'));
      await fill('第一次回执', '2000');
      expect(History(rows).outstanding, 100000);
      await tap(find.byTooltip('核对本笔缴费'));
      await fill('第二次回执', '1001');
      expect(find.text('核对金额不能超过待核对余额'), findsOneWidget);
      await fill('第二次回执', '1000');
      expect(rows, hasLength(3));
      expect(History(rows).outstanding, 0);
      expect(find.byTooltip('核对本笔缴费'), findsNothing);
      expect(find.textContaining('已核对'), findsOneWidget);
    },
  );
  testWidgets('phone adds and saves price history', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Memory? saved;
    await t.pumpWidget(
      MaterialApp(
        home: MemoryEditor(
          record: item,
          save: (old, next) async {
            saved = next;
          },
        ),
      ),
    );
    Future<void> tap(String s) async {
      final f = find.text(s);
      if (f.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          f,
          150,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap('添加记录');
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await t.enterText(fields.first, '商城');
    await t.enterText(fields.last, '100');
    await tap('确认');
    await tap('保存记忆');
    expect(saved!.activities.single.cents, 10000);
  });
}
