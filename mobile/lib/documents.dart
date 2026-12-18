import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:enough_mail/mime.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument, pdfrxFlutterInitialize;
import 'package:xml/xml.dart';

import 'actions.dart';
import 'ledger_data.dart';
import 'statement.dart';

String fingerprint(String seed) => sha256.convert(utf8.encode(seed)).toString();

String? _field(String text, String pattern) =>
    RegExp(pattern, caseSensitive: false).firstMatch(text)?.group(1)?.trim();

ImportPlan invoice(String text, {bool xml = false}) {
  String? amount, date, merchant, number;
  if (xml) {
    final document = XmlDocument.parse(text);
    String? field(List<String> names) {
      for (final name in names) {
        for (final e in document.descendants.whereType<XmlElement>()) {
          if (e.name.local == name && e.innerText.trim().isNotEmpty) {
            return e.innerText.trim();
          }
        }
      }
      return null;
    }

    amount = field([
      'TotalTax-includedAmount',
      'TotalTaxIncludedAmount',
      'TotalWithTax',
      'AmountWithTax',
      'JSHJ',
      '价税合计',
    ]);
    merchant = field(['SellerName', 'SellerTaxpayerName', 'XHFMC', '销售方名称']);
    number = field(['InvoiceNumber', 'InvoiceNo', 'FPHM', '发票号码']);
    date = field(['IssueTime', 'IssueDate', 'InvoiceDate', 'KPRQ', '开票日期']);
    final currency = field(['CurrencyCode', 'Currency', '币种']);
    if (currency != null && !['CNY', 'RMB', '人民币'].contains(currency)) {
      return ImportPlan([], ['非人民币发票']);
    }
  } else {
    amount = _field(
      text,
      r'(?:小写|价税合计|含税总额|发票金额|invoice total)[）)\s:：¥￥]*([\d,]+(?:\.\d{1,2})?)(?![.\d])',
    );
    date = _field(text, r'(?:开票日期|Invoice date)[：:\s]*([\d年月日./-]+)');
    merchant = _field(text, r'(?:销售方名称|销售方|Seller)[：:\s]+([^\r\n]{1,60})');
    number = _field(text, r'(?:发票号码|Invoice No\.?)[：:\s]*([a-zA-Z0-9-]+)');
  }
  final issued = statementDate(date ?? '');
  if (amount == null ||
      issued == null ||
      RegExp('红字|作废|USD|EUR|美元|欧元').hasMatch(text)) {
    return ImportPlan([], ['发票金额、币种或开票日期需核对']);
  }
  final cents = parseCents(amount.replaceAll(',', ''));
  final note = [
    merchant ?? '电子发票',
    if (number != null) '票号 $number',
  ].join(' · ');
  final id = number == null
      ? null
      : fingerprint('invoice:$number:$issued:$cents');
  return ImportPlan([
    Bill(
      issued,
      classify(note, false),
      -cents,
      note,
      id: id,
      voucher: number == null
          ? null
          : Voucher(number, issued, merchant ?? '电子发票'),
    ),
  ], []);
}

ImportPlan financeText(String text, {String title = ''}) {
  final input = '$title\n$text';
  if (RegExp(
    r'USD|EUR|HKD|JPY|GBP|美元|欧元|港币|日元|英镑|[$€£]',
    caseSensitive: false,
  ).hasMatch(input)) {
    return ImportPlan([], ['含外币，请分币种核对']);
  }
  if (RegExp('发票|invoice', caseSensitive: false).hasMatch(input) &&
      !input.contains('应还')) {
    return invoice(input);
  }
  final due = statementDate(
    _field(
          input,
          r'(?:到期还款日|最后还款日|还款截止日|还款日|payment due date)[：:\s]*([\d年月日./-]+)',
        ) ??
        '',
  );
  final amount = _field(
    input,
    r'(?:本期应还(?:款)?(?:总额|金额)?|全部应还|本期账单金额|statement balance)[：:\s人民币¥￥]*([\d,]+(?:\.\d{1,2})?)(?![.\d])',
  );
  final cards = <Position>[];
  if (due != null && amount != null) {
    final cents = parseCents(amount.replaceAll(',', ''));
    final bank = _field(input, r'([\u4e00-\u9fa5]{2,8}银行)') ?? '信用卡';
    final suffix = _field(input, r'(?:尾号|末四位)[为：:\s]*(\d{4})') ?? '';
    final name = '$bank $suffix'.trim();
    cards.add(
      Position(
        FinanceKind.card,
        name,
        cents,
        due,
        id: fingerprint('card:$name:$due:$cents'),
      ),
    );
  }
  final lines = input
      .split(RegExp(r'[\r\n]+'))
      .where(
        (s) => !RegExp(
          '还款|应还|余额|账单日|最低|应付|转账|due date|statement balance',
          caseSensitive: false,
        ).hasMatch(s),
      );
  final plan = parseTimeline(lines.join('\n'));
  return ImportPlan(plan.rows, [
    ...plan.skipped,
    if (cards.isEmpty && plan.rows.isEmpty) '未找到完整日期和有明确方向的交易',
  ], cards);
}

Future<ImportPlan> documentImport(Uint8List bytes, String name) async {
  final lower = name.toLowerCase();
  if (lower.endsWith('.xml')) return invoice(utf8.decode(bytes), xml: true);
  if (lower.endsWith('.eml')) {
    final raw = latin1.decode(bytes);
    final normalized = raw.contains('\r\n\r\n')
        ? bytes
        : latin1.encode(raw.replaceAll(RegExp(r'\r?\n'), '\r\n'));
    return parseMail(MimeMessage.parseFromData(normalized));
  }
  if (!lower.endsWith('.pdf')) {
    throw const FormatException('请选择 PDF、XML 或 EML 文件');
  }
  return financeText(await pdfText(bytes));
}

Future<String> pdfText(Uint8List bytes, {int? maxChars}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openData(bytes);
  try {
    if (doc.pages.length > 150) {
      throw const FormatException('请将 PDF 拆分为 150 页以内');
    }
    final buffer = StringBuffer();
    for (final page in doc.pages) {
      final content = await page.loadText();
      buffer.writeln(content?.fullText ?? '');
      if (maxChars != null && buffer.length > maxChars) {
        throw const FormatException('PDF 内容过长，请分段导入');
      }
    }
    final text = buffer.toString();
    if (text.trim().isEmpty) throw const FormatException('无文字层，请先识别图片中的文字');
    return text;
  } finally {
    await doc.dispose();
  }
}

Future<ImportPlan> parseMail(MimeMessage mail) async {
  final plans = <ImportPlan>[];
  final errors = <String>[];
  for (final part in mail.allPartsFlat) {
    final name = part.decodeFileName();
    if (name == null ||
        !RegExp(r'\.(pdf|xml|csv|tsv)$', caseSensitive: false).hasMatch(name)) {
      continue;
    }
    try {
      final bytes = part.decodeContentBinary();
      if (bytes == null || bytes.isEmpty) throw const FormatException();
      final plan = RegExp(r'\.(csv|tsv)$', caseSensitive: false).hasMatch(name)
          ? parseStatement(utf8.decode(bytes))
          : await documentImport(bytes, name);
      plans.add(
        ImportPlan(plan.rows, [
          for (final warning in plan.skipped) '$name · $warning',
        ], plan.positions),
      );
    } catch (_) {
      errors.add('附件无法读取 · $name');
    }
  }
  try {
    final plain = mail.decodeTextPlainPart();
    final text = plain != null && plain.trim().isNotEmpty
        ? plain
        : mail
                  .decodeTextHtmlPart()
                  ?.replaceAll(
                    RegExp(
                      r'<(?:br|/p|/tr|/div)\b[^>]*>',
                      caseSensitive: false,
                    ),
                    '\n',
                  )
                  .replaceAll(RegExp(r'<[^>]+>'), ' ')
                  .replaceAll('&nbsp;', ' ') ??
              '';
    final body = financeText(text, title: mail.decodeSubject() ?? '');
    if (body.rows.isNotEmpty ||
        body.positions.isNotEmpty ||
        !plans.any((p) => p.rows.isNotEmpty || p.positions.isNotEmpty)) {
      plans.add(body);
    }
  } catch (_) {
    errors.add('邮件正文无法识别');
  }
  // Keep invoice IDs shared with PDF/XML import. Identical purchases within
  // a message need separate IDs, even when the amount and note are equal.
  final source = fingerprint(
    jsonEncode([
      mail.getHeaderValue('message-id'),
      mail.getHeaderValue('from'),
      mail.getHeaderValue('date'),
      mail.getHeaderValue('subject'),
    ]),
  );
  final occurrences = <String, int>{};
  Bill identify(Bill bill) {
    if (bill.id.length == 64) return bill;
    final fields = bill.toJson()..remove('id');
    final seed = fingerprint(jsonEncode([source, fields]));
    final index = occurrences.update(seed, (n) => n + 1, ifAbsent: () => 1);
    return Bill(
      bill.date,
      bill.category,
      bill.cents,
      bill.note,
      id: fingerprint('mail:$seed:$index'),
      reference: bill.reference,
      voucher: bill.voucher,
    );
  }

  return ImportPlan(
    plans.expand((p) => p.rows).map(identify).toList(),
    [...errors, ...plans.expand((p) => p.skipped)],
    {for (final p in plans.expand((p) => p.positions)) p.id: p}.values.toList(),
  );
}
