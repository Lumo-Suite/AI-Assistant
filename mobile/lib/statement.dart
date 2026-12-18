import 'package:csv/csv.dart';

import 'actions.dart';
import 'ledger_data.dart';

DateTime? statementDate(String text) {
  final m = RegExp(r'((?:20|21)\d{2})[-/.年](\d{1,2})[-/.月](\d{1,2})(?!\d)')
      .firstMatch(text);
  if (m == null) return null;
  final date = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  if (date.month != int.parse(m[2]!) || date.day != int.parse(m[3]!)) {
    return null;
  }
  return date;
}

String classify(String title, bool positive) {
  final options = positive ? income : expense;
  for (final name in options) {
    if (title.contains(name)) return name;
  }
  if (!positive) {
    if (RegExp('饭|咖啡|外卖|餐|食堂').hasMatch(title)) return '餐饮';
    if (RegExp('地铁|滴滴|出租车|打车').hasMatch(title)) return '交通';
    if (RegExp('酒店|机票|火车票').hasMatch(title)) return '旅行';
  }
  return options.last;
}

ImportPlan parseTimeline(String input) {
  final rows = <Bill>[], skipped = <String>[];
  DateTime? date;
  String note = '';
  final datePattern = RegExp(r'\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?');
  final pricePattern = RegExp(
    r'(收入|支出|[+\-−])\s*[:：]?\s*[¥￥]?\s*((?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2})\.\d{2})(?![\d.]|,\d)',
  );
  for (final (index, value) in input.split('\n').indexed) {
    var text = value.trim();
    if (text.isEmpty) continue;
    void skip(String reason) {
      skipped.add('第 ${index + 1} 行 · $reason');
      note = '';
    }

    if (datePattern.hasMatch(text)) {
      date = statementDate(text);
      text = text.replaceFirst(datePattern, '').trim();
      note = '';
      if (date == null) {
        skip('日期错误');
        continue;
      }
    } else if (RegExp(r'^\d{1,2}[月/-]\d{1,2}日?').hasMatch(text)) {
      date = null;
      skip('日期缺少年份');
      continue;
    }
    text = text.replaceAll(RegExp(r'\d{1,2}:\d{2}(:\d{2})?'), '').trim();
    if (text.isEmpty) continue;
    if (RegExp(
      r'USD|EUR|HKD|JPY|GBP|美元|欧元|港币|日元|英镑|[$€£]',
      caseSensitive: false,
    ).hasMatch(text)) {
      skip('非人民币交易');
      continue;
    }
    if (RegExp('余额|合计|累计|总计|汇总|待支付|已关闭|失败|优惠|退款|本月|本周|信用卡还款').hasMatch(text)) {
      skip('汇总、退款或未确认交易');
      continue;
    }
    final matches = pricePattern.allMatches(text).toList();
    if (matches.isEmpty) {
      if (RegExp(r'[¥￥]|\d+\.\d+|收入|支出').hasMatch(text)) {
        skip('金额或方向不明');
      } else {
        note = text;
      }
      continue;
    }
    final m = matches.first;
    final rest = text.replaceFirst(m[0]!, '').trim();
    if (matches.length > 1 ||
        RegExp(r'[¥￥]|\d+\.\d+|[+\-−]|收入|支出').hasMatch(rest)) {
      skip('金额或方向冲突');
      continue;
    }
    if (date == null) {
      skip('缺少完整日期');
      continue;
    }
    final positive = m[1] == '+' || m[1] == '收入';
    final title = rest.isEmpty ? note : rest;
    try {
      final cents = parseCents(m[2]!.replaceAll(',', ''));
      rows.add(
        Bill(date, classify(title, positive), positive ? cents : -cents, title),
      );
      note = '';
    } on FormatException {
      skip('无效金额');
    }
  }
  return ImportPlan(rows, skipped);
}

class ImportPlan {
  ImportPlan(this.rows, this.skipped, [this.positions = const []]);
  final List<Position> positions;
  final List<Bill> rows;
  final List<String> skipped;
}

ImportPlan parseStatement(String input) {
  final text = input
      .replaceFirst('\ufeff', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final lines = text.split('\n');
  final index = lines.indexWhere(headerLine);
  if (index < 0) throw const FormatException('缺少日期或金额列');
  final delimiter = lines[index].contains('\t') && !lines[index].contains(',')
      ? '\t'
      : ',';
  final rows = CsvToListConverter(
    fieldDelimiter: delimiter,
    eol: '\n',
    shouldParseNumbers: false,
    allowInvalid: false,
  ).convert(lines.skip(index).join('\n'));
  return parseRows(rows, index);
}

bool headerLine(String line) =>
    RegExp('日期|交易时间|付款时间|记账时间').hasMatch(line) &&
    (line.contains('金额') ||
        line.contains('收入') && line.contains('支出') ||
        line.contains('借方') && line.contains('贷方'));

ImportPlan parseRows(
  List<List<dynamic>> rows,
  int index, {
  String source = '',
}) {
  final headers = rows.first
      .map((c) => c.toString().trim().replaceAll(RegExp(r'[\s（()）]'), ''))
      .toList();
  final accepted = <Bill>[], skipped = <String>[];
  for (final (i, row) in rows.skip(1).indexed) {
    if (row.every((v) => v.toString().trim().isEmpty)) continue;
    String get(List<String> aliases) {
      for (final a in aliases) {
        final n = headers.indexOf(a);
        if (n >= 0 && n < row.length) {
          final value = row[n].toString().trim();
          if (value.isNotEmpty && value != '/') return value;
        }
      }
      return '';
    }

    try {
      if (row.contains(null)) throw const FormatException('含公式，需转为数值');
      final currency = get(['币种', '交易币种', '货币']).toUpperCase();
      if (currency.isNotEmpty &&
          !['CNY', 'RMB', '人民币', '人民币元'].contains(currency)) {
        throw const FormatException('非人民币交易');
      }
      final status = get(['交易状态', '当前状态', '状态']);
      if (status.isNotEmpty &&
          ![
            '交易成功',
            '支付成功',
            '收款成功',
            '已收钱',
            '已转账',
            '成功',
            '已完成',
            '已支付',
          ].contains(status)) {
        throw FormatException('未确认交易状态 $status');
      }
      final date = statementDate(get(['交易时间', '付款时间', '记账时间', '日期', '交易日期']));
      if (date == null) throw const FormatException('日期无效');
      var direction = get(['收/支', '收支', '收支类型', '类型']);
      String clean(String raw) {
        final n = raw.replaceAll(RegExp(r'[¥￥\s]'), '');
        if (n.contains(',') &&
            !RegExp(r'^[+-]?\d{1,3}(,\d{3})+(\.\d{1,2})?$').hasMatch(n)) {
          throw const FormatException('金额分隔符错误');
        }
        return n.replaceAll(',', '');
      }

      var amount = clean(get(['金额', '金额元', '交易金额', '交易金额元']));
      if (amount.isEmpty) {
        final credit = clean(
          get(['收入', '收入金额', '收入金额元', '贷方金额', '贷方发生额', '贷方']),
        );
        final debit = clean(
          get(['支出', '支出金额', '支出金额元', '借方金额', '借方发生额', '借方']),
        );
        bool present(String n) =>
            n.isNotEmpty && n != '-' && !RegExp(r'^0+(\.0+)?$').hasMatch(n);
        if (present(credit) == present(debit)) {
          throw const FormatException('收支列缺失或冲突');
        }
        direction = present(credit) ? '收入' : '支出';
        amount = present(credit) ? credit : debit;
      }
      final positive = switch (direction) {
        '收入' || '收' => true,
        '支出' || '支' => false,
        '' when amount.startsWith('-') => false,
        '' when amount.startsWith('+') => true,
        _ => throw const FormatException('收支方向不明'),
      };
      if (positive && amount.startsWith('-') ||
          !positive && amount.startsWith('+')) {
        throw const FormatException('收支和符号冲突');
      }
      final cents = parseCents(amount.replaceFirst(RegExp(r'^[+-]'), ''));
      final note = [
        get(['交易对方', '商户']),
        get(['商品说明', '商品', '摘要', '备注']),
      ].where((s) => s.isNotEmpty).toSet().join(' · ');
      final category = classify(get(['分类', '交易分类', '交易类型']) + note, positive);
      final reference = get([
        '交易单号',
        '交易号',
        '交易流水号',
        '流水号',
        '银行流水号',
        '订单号',
        '商户单号',
      ]);
      accepted.add(
        Bill(
          date,
          category,
          positive ? cents : -cents,
          note,
          reference: reference.isEmpty || reference == '-' ? null : reference,
        ),
      );
    } on FormatException catch (e) {
      skipped.add('$source第 ${index + i + 2} 行 · ${e.message}');
    }
  }
  return ImportPlan(accepted, skipped);
}

({int? cents, DateTime? date, String note, bool incoming}) receipt(
  String text,
) {
  final lines = text
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final money = RegExp(
    r'(?:[¥￥]|实付|支付金额|付款金额|合计|[+-])\s*[:：]?\s*[-+¥￥]?\s*([0-9][0-9,]*(?:\.\d{1,2})?)(?![\d.])',
  );
  final ordered = [
    ...lines.where((s) => RegExp('实付|支付金额|付款金额').hasMatch(s)),
    ...lines.where(
      (s) => !RegExp('余额|优惠|原价|折扣|积分').hasMatch(s) && statementDate(s) == null,
    ),
  ];
  int? cents;
  for (final line in ordered) {
    final match =
        money.firstMatch(line) ?? RegExp(r'^(\d+\.\d{2})元?$').firstMatch(line);
    if (match != null) {
      try {
        cents = parseCents(match[1]!.replaceAll(',', ''));
        break;
      } on FormatException {
        continue;
      }
    }
  }
  final note =
      lines
          .where(
            (s) =>
                s.length <= 60 &&
                !RegExp('成功|金额|余额|支付|已完成|单号|[¥￥]|\\d').hasMatch(s),
          )
          .firstOrNull ??
      '';
  return (
    cents: cents,
    date: statementDate(text),
    note: note,
    incoming: RegExp('收款成功|收入|已到账|退款成功').hasMatch(text),
  );
}
