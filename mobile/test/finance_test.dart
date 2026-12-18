import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/documents.dart';
import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/positions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mail identity survives replay without dropping identical purchases', () async {
    Future<List<String>> ids(String id) async {
      final bytes = utf8.encode(
        'Message-ID: <$id@example.com>\nSubject: statement\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n\n2026-12-17 地铁 -2.00\n2026-12-17 地铁 -2.00\n',
      );
      return (await documentImport(
        bytes,
        'test.eml',
      )).rows.map((b) => b.id).toList();
    }

    final first = await ids('message1');
    expect(first.toSet(), hasLength(2));
    expect(await ids('message1'), first);
    expect(await ids('message2'), isNot(first));
  });
  test('calendar excludes paused subscriptions and amounts', () {
    final today = DateTime(2026, 12, 15);
    final text = calendarFile([
      Position(FinanceKind.card, '示例卡', 98765, today),
      Position(FinanceKind.subscription, '暂停服务', 200, today, paused: true),
    ], today);
    expect(text, contains('DTSTART:20261215T090000'));
    expect(text, contains('信用卡还款 示例卡'));
    expect(text, isNot(contains('987.65')));
    expect(text, isNot(contains('暂停服务')));
  });
  test('partial payment changes liabilities without creating a purchase', () {
    final date = DateTime(2026, 12, 15);
    final card = Position(FinanceKind.card, '卡', 10000, date);
    final book = Book([], {}, [
      card,
      Position(FinanceKind.asset, '现金', 40000, date),
      Position(FinanceKind.debt, '欠款', 5000, date),
    ]);
    expect(book.netWorth, 25000);
    final next = book.replacePosition(card.pay(5000));
    expect(next.netWorth, 30000);
    expect(next.items, isEmpty);
    expect(() => card.pay(10001), throwsFormatException);
    expect(next.replacePosition(card.pay(10000)).due(date), isEmpty);
    expect(Book.decode(jsonEncode(next)).netWorth, 30000);
    expect(Book.decode('{"items":[],"budgets":{}}').positions, isEmpty);
  });
  test('renew preserves anchor across February, backup and pause', () {
    final s = Position(
      FinanceKind.subscription,
      '月费',
      5000,
      DateTime(2028, 1, 31),
    );
    final feb = s.renew();
    expect(feb.date, DateTime(2028, 2, 29));
    expect(
      Book.decode(jsonEncode(Book([], {}, [feb]))).positions.single
          .renew()
          .date,
      DateTime(2028, 3, 31),
    );
    expect(Book([], {}, [feb.change(paused: true)]).due(feb.date), isEmpty);
    expect(Book([], {}, [feb]).due(DateTime(2028, 2, 21)), isEmpty);
    expect(Book([], {}, [feb]).due(DateTime(2028, 2, 22)), hasLength(1));
  });
  test('XML and text invoice identify same document', () async {
    final xml = await documentImport(
      File('examples/示例发票.xml').readAsBytesSync(),
      'a.xml',
    );
    final paper = financeText(
      '电子发票\n发票号码 DEMO20261215\n开票日期 2026-12-15\n价税合计（小写）￥528.30',
    );
    expect(xml.rows.single.cents, -52830);
    expect(paper.rows.single.id, xml.rows.single.id);
  });
  test('EML statement separates credit and purchase', () async {
    final plan = await documentImport(
      File('examples/示例邮件.eml').readAsBytesSync(),
      'a.eml',
    );
    expect(plan.rows.single.cents, -26830);
    expect(plan.positions.single.outstanding, 26830);
    expect(plan.positions.single.date, DateTime(2026, 12, 21));
  });
  testWidgets('management view on a phone', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = Book([], {}, [
      Position(FinanceKind.card, '测试卡', 10000, DateTime.now()),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Holdings(
          data: data,
          save: (next) async => true,
          initial: FinanceKind.card,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记录还款'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认还款记录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已结清'), findsOneWidget);
  });
  test(
    'mail combines card details and CSV even if an attachment fails',
    () async {
      final csv = base64Encode(
        utf8.encode('日期,收支,金额,备注\n2026-12-01,支出,1280.50,酒店'),
      );
      final mail = utf8.encode('''From: demo@example.com
Subject: Card statement
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="demo"

--demo
Content-Type: text/plain; charset=UTF-8
Content-Transfer-Encoding: 8bit

示例银行 信用卡 尾号 1234
到期还款日 2026-12-21
本期应还金额 1,280.50
--demo
Content-Type: text/csv; name="rows.csv"
Content-Disposition: attachment; filename="rows.csv"
Content-Transfer-Encoding: base64

$csv
--demo
Content-Type: application/xml; name="broken.xml"
Content-Disposition: attachment; filename="broken.xml"

<a>
--demo--
''');
      final plan = await documentImport(mail, 'demo.eml');
      expect(plan.rows.single.cents, -128050);
      expect(plan.positions.single.outstanding, 128050);
      expect(plan.skipped.join(), contains('broken.xml'));
    },
  );
  test('statement accepts thousands and excludes foreign totals', () {
    final plan = financeText('2026-12-10 酒店 -1,280.50\n2026-12-12 交通 -1,23.20');
    expect(plan.rows.single.cents, -128050);
    expect(financeText('2026-12-10 酒店 -1.00 gbp').rows, isEmpty);
  });
}
