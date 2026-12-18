import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/claims.dart';
import 'package:ai_assistant/documents.dart';
import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/reconciliation.dart';
import 'package:ai_assistant/statement.dart';
import 'package:ai_assistant/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2026, 11, 30);
  final account = Position(FinanceKind.asset, '银行卡', 100000, date);
  final original = Bill(
    date,
    '旅行',
    -52830,
    '示例酒店 · 住宿',
    accountId: account.id,
    reference: 'BANK-1',
  );
  final book = Book([], {}, [account]).put(original);
  final plan = invoice(File('examples/示例发票.xml').readAsStringSync(), xml: true);
  final row = plan.rows.single;
  Book link(Book data, Bill b) => Reconciliation(data, [
    b,
  ]).apply([b], {b.id: data.items.single}, [], data.budgets);

  test('same reference checks direction, amount, date and merchant before acknowledging', () {
    final a = parseStatement('日期,金额,商户,交易单号\n2026-11-30,-528.30,示例酒店,BANK-1')
        .rows
        .single;
    final b = parseStatement(
      '日期\t金额\t商户\t流水号\n2026-11-30\t-528.30\t示例酒店\tBANK-1',
    ).rows.single;
    expect(a.reference, 'BANK-1');
    expect(Reconciliation(Book([], {}), [a, b]).repeated, 1);
    final wrong = [
      Bill(date, '其他', -101, '示例酒店', id: original.id),
      Bill(date, '工资', 52830, '示例酒店', reference: a.reference),
      Bill(date, '其他', a.cents, '另一商户', reference: a.reference),
      Bill(
        DateTime(2026, 12),
        a.category,
        a.cents,
        a.note,
        reference: a.reference,
      ),
    ];
    final review = Reconciliation(book, [a, ...wrong]);
    expect(review.repeated, 1);
    expect(review.conflicts, hasLength(4));
    expect(recordedMail(book, ImportPlan([a, ...wrong], [])).rows, [a]);
  });
  test('platform and bank proofs survive restart and never alter total', () {
    final payment = Bill(
      DateTime(2026, 12, 1),
      '旅行',
      -52830,
      '示例酒店',
      reference: 'PAY-1',
    );
    final data = Book.decode(jsonEncode(link(book, payment)));
    expect(data.netWorth, 47170);
    expect(data.items.single.proofs.single.id, payment.id);
    expect(
      Reconciliation(data, [
        Bill(
          payment.date,
          payment.category,
          payment.cents,
          payment.note,
          reference: 'PAY-1',
        ),
      ]).repeated,
      1,
    );
    expect(recordedMail(data, ImportPlan([payment], [])).rows.single, payment);
    expect(() => data.remove(data.items.single), throwsFormatException);
    expect(BackupMerge(data, Book([payment], {})).added, 0);
    expect(BackupMerge(Book([payment], {}), data).added, 0);
  });
  test('cross-month invoice preserves balance, no double claim, detach allows reattachment', () {
    final linked = link(book, row);
    expect(linked.netWorth, 47170);
    expect(linked.items.single.date, date);
    expect(linked.vouchers.keys.single, 'DEMO20261215');
    expect(linked.month(DateTime(2026, 12)), isEmpty);
    expect(recordedMail(linked, plan).rows.single, row);
    final bill = linked.items.single;
    expect(
      () => linked.refund(bill, [Refund(50, date)]),
      throwsFormatException,
    );
    expect(() => linked.remove(bill), throwsFormatException);
    final conflicting = Bill(
      row.date,
      '其他',
      -100,
      'test',
      voucher: Voucher(' demo20261215 ', row.date, '示例酒店'),
    );
    expect(Reconciliation(linked, [row, conflicting]).conflicts, hasLength(1));
    expect(BackupMerge(linked, Book([conflicting], {})).added, 0);
    expect(
      () => Book.decode(jsonEncode(linked.copy(items: [bill, conflicting]))),
      throwsFormatException,
    );
    expect(
      () => Book.decode(
        jsonEncode(
          linked.copy(
            items: [
              bill.withRefunds([Refund(1, date)]),
            ],
          ),
        ),
      ),
      throwsFormatException,
    );
    final detached = Book([row], {}).attach(row, null);
    expect(recordedMail(detached, plan).rows, isEmpty);
    final recovered = Reconciliation(detached, [row]);
    expect(recovered.requiredLinks.keys.single, row.id);
    expect(
      recovered.apply([row], {}, [], {}).items.single.voucher!.key,
      row.voucher!.key,
    );
  });
  test('encrypted claim and annual export distinguish income date from invoice date', () async {
    final linked = link(book, row);
    final income = Bill(DateTime(2026, 1), '工资', 150000, '+SUM(1)');
    final updated = linked
        .attach(
          linked.items.single,
          row.voucher!.update('=company', ClaimStatus.paid, deduction: '@核实材料'),
        )
        .put(income)
        .put(Bill(DateTime(2025), '工资', 12000, '去年'));
    const password = 'sample key for test';
    final vault = await Vault.create(password);
    final raw = await vault.seal(updated);
    expect(raw, isNot(contains('company')));
    final decoded = (await Vault.open(raw, password)).$2;
    expect(decoded.vouchers.values.single.voucher!.status, ClaimStatus.paid);
    final csv = annualCsv(decoded, 2026);
    for (final s in [
      "'=company",
      "'@核实材料",
      "'+SUM(1)",
      '已回款',
      '528.30',
      '1500.00',
      '2026-11-30',
      '2026-12-15',
    ]) {
      expect(csv, contains(s));
    }
    expect(csv, isNot(contains('去年')));
  });

  testWidgets('ignore only conflicting items after confirmation', (
    tester,
  ) async {
    final other = Bill(date, '交通', -1020, '打车');
    final clash = Bill(date, '旅行', -50, '酒店', reference: original.reference);
    ImportPlan? ignored;
    await tester.pumpWidget(
      MaterialApp(
        home: ImportReview(
          data: book,
          plan: ImportPlan([clash, other], []),
          onIgnore: (p) async {
            ignored = p;
          },
        ),
      ),
    );
    await tester.tap(find.text('忽略冲突记录 · 1 项'));
    await tester.pumpAndSettle();
    expect(ignored, isNull);
    await tester.tap(find.text('确认忽略'));
    await tester.pumpAndSettle();
    expect(ignored!.rows, [clash]);
    expect(find.text('确认导入 1 笔'), findsOneWidget);
    expect(find.textContaining('忽略冲突记录'), findsNothing);
  });
  testWidgets(
    'phone links invoice, saves project and status and removes proof with confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Book? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.push<Book>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => ImportReview(data: book, plan: plan),
                    ),
                  );
                },
                child: const Text('核对'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('核对'));
      expect(find.text('确认导入 0 笔'), findsOneWidget);
      await tap(find.byTooltip('匹配发票'));
      await tap(find.text(original.note));
      expect(find.text('支出 ¥0.00'), findsOneWidget);
      await tap(find.text('确认导入 1 笔'));
      expect(result!.netWorth, book.netWorth);
      await tester.pumpWidget(
        MaterialApp(
          home: Claims(
            data: result!,
            save: (next) async {
              result = next;
              return true;
            },
            year: 2026,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(find.text('示例酒店'));
      await tester.enterText(find.byType(TextFormField).first, '东京差旅');
      await tap(find.byType(DropdownButtonFormField<ClaimStatus>));
      await tap(find.text('已批准').last);
      await tap(find.text('保存报销记录'));
      expect(result!.items.single.voucher!.status, ClaimStatus.approved);
      await tap(find.text('东京差旅'));
      await tap(find.text('解除发票关联'));
      await tap(find.text('确认解除'));
      expect(result!.vouchers, isEmpty);
      expect(result!.items.single.id, original.id);
    },
  );
}
