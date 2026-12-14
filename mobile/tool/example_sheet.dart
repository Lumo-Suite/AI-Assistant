import 'dart:io';

import 'package:excel_community/excel_community.dart';

void main() {
  final doc = Excel.createExcel();
  doc.rename('Sheet1', '模拟流水');
  final sheet = doc['模拟流水'];
  sheet.appendRow(['日期', '收入金额', '支出金额', '备注'].map(TextCellValue.new).toList());
  for (final row in [
    ('2026-11-10', 0, 20, '咖啡'),
    ('2026-12-10', 200, 0, '兼职'),
    ('2026-12-11', 0, 35, '午餐'),
    ('2026-12-11', 0, 35, '午餐'),
    ('2026-12-12', 0, 10, '地铁'),
    ('2026-12-13', 1, 1, '冲突示例'),
  ]) {
    sheet.appendRow([
      TextCellValue(row.$1),
      IntCellValue(row.$2),
      IntCellValue(row.$3),
      TextCellValue(row.$4),
    ]);
  }
  File('examples/模拟流水.xlsx').writeAsBytesSync(doc.encode()!);
}
