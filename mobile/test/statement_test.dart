import 'dart:typed_data';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/statement.dart';
import 'package:ai_assistant/workbook.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:excel_community/excel_community.dart';

void main() {
  test('multiple worksheets, dates and split columns', () {
    final doc = Excel.createExcel();
    final page = doc['交易'];
    page.appendRow(
      ['日期', '收入金额', '支出金额', '备注'].map(TextCellValue.new).toList(),
    );
    page.appendRow([
      DateCellValue(year: 2026, month: 12, day: 15),
      null,
      DoubleCellValue(35.25),
      TextCellValue('午餐'),
    ]);
    page.appendRow([
      TextCellValue('2026/12/14'),
      IntCellValue(200),
      IntCellValue(0),
      TextCellValue('兼职'),
    ]);
    page.appendRow([
      TextCellValue('2026/12/14'),
      IntCellValue(200),
      IntCellValue(100),
      TextCellValue('冲突'),
    ]);
    page.appendRow([
      TextCellValue('2026/12/14'),
      FormulaCellValue('SUM(B2:B3)'),
    ]);
    final plan = workbook(Uint8List.fromList(doc.encode()!));
    expect(plan.rows.map((e) => e.cents), [
      -3525,
      20000,
    ], reason: plan.skipped.join(';'));
    expect(plan.skipped.where((e) => e.contains('交易')), hasLength(2));
  });
  test('mixed currency and ambiguous decimal fail closed', () {
    final plan = parseStatement(
      '日期,收支,金额,币种\n2026-12-15,支出,23.01,USD\n2026-12-15,收入,"23,01",CNY\n2026-12-15,支出,28.30,人民币',
    );
    expect(plan.rows.single.cents, -2830);
    expect(plan.skipped.length, 2);
  });
  test('timeline excludes totals and ambiguous dates', () {
    final plan = parseTimeline(
      '2026年12月15日\n咖啡店\n12:35 -28.50\n工资 +500.00\n合计 +471.50\n原价 -33.00 现价 -29.00\n12月13日\n地铁 -3.00',
    );
    expect(plan.rows.map((e) => e.cents), [-2850, 50000]);
    expect(plan.rows.first.note, '咖啡店');
    expect(plan.skipped.length, 4);
  });
  test('current month excludes future items and compares equal periods over year boundary', () {
    final now = DateTime(2027, 1, 10);
    final book = Book(
      [
        Bill(now, '餐饮', -3000, ''),
        Bill(DateTime(2026, 12, 10), '餐饮', -1000, ''),
        Bill(DateTime(2026, 12, 11), '交通', -20000, ''),
        Bill(DateTime(2027, 1, 11), '交通', -30000, ''),
      ],
      {'2027-01': 5200},
    );
    final lines = monthlyReport(book, now, now);
    expect(lines, contains('较上月同期多支出 ¥20.00'));
    expect(lines.last, contains('日均可用 ¥1.00'));
  });
}
