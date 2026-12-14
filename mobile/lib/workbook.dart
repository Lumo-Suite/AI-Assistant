import 'dart:typed_data';

import 'package:excel_community/excel_community.dart';

import 'ledger_data.dart';
import 'statement.dart';

ImportPlan workbook(Uint8List bytes) {
  final excel = Excel.decodeBytes(bytes);
  final bills = <Bill>[], warnings = <String>[];
  for (final entry in excel.tables.entries) {
    final name = entry.key;
    final table = entry.value;
    if (table.maxRows * table.maxColumns > 1000000 || table.maxRows > 50000) {
      throw const FormatException('请拆分过大的工作表');
    }
    final rows = table.rows;
    final index = rows.indexWhere(
      (r) => headerLine(r.map((c) => c?.value ?? '').join('\t')),
    );
    if (index < 0) {
      warnings.add('$name · 未找到表头');
      continue;
    }
    final converted = [
      for (final row in rows.skip(index))
        [
          for (final cell in row)
            cell?.value is FormulaCellValue
                ? null
                : cell?.value?.toString() ?? '',
        ],
    ];
    final plan = parseRows(converted, index, source: '$name · ');
    bills.addAll(plan.rows);
    warnings.addAll(plan.skipped);
  }
  return ImportPlan(bills, warnings);
}
