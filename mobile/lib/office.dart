import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:excel_community/excel_community.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:html/dom.dart' show Text;
import 'package:xml/xml.dart';

import 'documents.dart';
import 'knowledge.dart';

const libraryExtensions = [
  'txt',
  'md',
  'csv',
  'html',
  'htm',
  'pdf',
  'docx',
  'xlsx',
  'pptx',
];
const maxFileSize = 10 * 1024 * 1024;
const maxText = 200000;

Memory privateOriginal(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > maxFileSize) {
    throw const FormatException('原件为空或超过 10 MB');
  }
  bool starts(List<int> magic) =>
      bytes.length >= magic.length &&
      listEquals(bytes.sublist(0, magic.length), magic);
  final ext = starts(ascii.encode('%PDF-'))
      ? 'pdf'
      : starts([0xff, 0xd8, 0xff])
      ? 'jpg'
      : starts([137, 80, 78, 71, 13, 10, 26, 10])
      ? 'png'
      : bytes.length >= 12 &&
            const {
              'ftypheic',
              'ftypheix',
              'ftypmif1',
            }.contains(String.fromCharCodes(bytes, 4, 12))
      ? 'heic'
      : null;
  if (ext == null) throw const FormatException('请选择 PDF、JPEG、PNG 或 HEIC 原件');
  return Memory(
    subject: Subject.document,
    title: '私密资料',
    body: '加密原件',
    date: DateTime.now(),
    fileName: '原件.$ext',
    digest: sha256.convert(bytes).toString(),
    allowed: false,
  );
}

Subject classifyFile(String name, String content) {
  final sample =
      '$name\n${content.substring(0, content.length.clamp(0, 1000))}';
  if (RegExp(
    '保修|退换货|购物小票|购买凭证|warranty',
    caseSensitive: false,
  ).hasMatch(sample)) {
    return Subject.purchase;
  }
  if (RegExp(
    '登机牌|航班|登机口|行程单|酒店预订|itinerary|boarding pass',
    caseSensitive: false,
  ).hasMatch(sample)) {
    return Subject.travel;
  }
  if (RegExp('租约|合同|协议书|contract', caseSensitive: false).hasMatch(sample)) {
    return Subject.contract;
  }
  return Subject.document;
}

String htmlText(String input) {
  final doc = html.parse(input);
  for (final tag in doc.querySelectorAll(
    'script,style,noscript,template,iframe,svg',
  )) {
    tag.remove();
  }
  for (final tag in doc.querySelectorAll('br,p,li,h1,h2,h3,tr,div,section')) {
    tag.append(Text('\n'));
  }
  return (doc.body?.text ?? '')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n\s*\n+'), '\n')
      .trim();
}

String _readFile((String, Uint8List) args) {
  final (ext, bytes) = args;
  if (['htm', 'html'].contains(ext)) return htmlText(utf8.decode(bytes));
  if (['txt', 'md', 'csv'].contains(ext)) return utf8.decode(bytes);
  final zip = ZipDecoder().decodeBytes(bytes, throwOnError: true);
  if (zip.length > 2000 ||
      zip.fold<int>(0, (sum, entry) => sum + entry.size) > 32 * 1024 * 1024) {
    throw const FormatException('压缩包展开后过大');
  }
  XmlDocument part(String name) {
    final file = zip.findFile(name);
    if (file == null) throw const FormatException('文件缺少正文');
    final content = utf8.decode(file.content);
    if (content.contains('<!DOCTYPE')) throw const FormatException('不支持该文档结构');
    return XmlDocument.parse(content);
  }

  final output = StringBuffer();
  void line(String s) {
    output.writeln(s);
    if (output.length > maxText) throw const FormatException('内容过长，请拆分文件');
  }

  void paragraphs(XmlDocument doc) {
    bool off(String? value) =>
        const {'0', 'false', 'off'}.contains(value?.toLowerCase());
    // Drop whole hidden subtrees before collecting text, including nested groups.
    final excluded = <XmlElement>{};
    for (final node in doc.descendants.whereType<XmlElement>()) {
      if (ext == 'docx') {
        if (node.name.local == 'del' || node.name.local == 'moveFrom') {
          excluded.add(node);
        }
        if (node.name.local == 'r') {
          for (final properties in node.childElements.where(
            (e) => e.name.local == 'rPr',
          )) {
            for (final flag in properties.childElements.where(
              (e) => e.name.local == 'vanish',
            )) {
              final value = flag.attributes
                  .where((a) => a.name.local == 'val')
                  .firstOrNull
                  ?.value;
              if (!off(value)) excluded.add(node);
            }
          }
        }
      } else if (node.name.local == 'cNvPr' &&
          node.getAttribute('hidden') != null &&
          !off(node.getAttribute('hidden'))) {
        final shape = node.parentElement?.parentElement;
        if (shape != null) excluded.add(shape);
      }
    }
    for (final element in excluded) {
      element.remove();
    }
    for (final p in doc.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'p',
    )) {
      final buffer = StringBuffer();
      for (final e in p.descendants.whereType<XmlElement>()) {
        switch (e.name.local) {
          case 't':
            buffer.write(e.innerText);
          case 'tab':
            buffer.write('\t');
          case 'br':
            buffer.writeln();
        }
      }
      if (buffer.isNotEmpty) line(buffer.toString());
    }
  }

  switch (ext) {
    case 'docx':
      paragraphs(part('word/document.xml'));
    case 'pptx':
      final paths = <String?, String?>{
        for (final link in part(
          'ppt/_rels/presentation.xml.rels',
        ).rootElement.childElements)
          if (link.getAttribute('TargetMode') != 'External')
            link.getAttribute('Id'): link.getAttribute('Target'),
      };
      for (final slide
          in part('ppt/presentation.xml').descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 'sldId')) {
        final path = paths[slide.getAttribute('r:id')];
        if (path == null) throw const FormatException('幻灯片索引无效');
        final page = part(
          path.startsWith('/') ? path.substring(1) : 'ppt/$path',
        );
        if (const {
          '0',
          'false',
          'off',
        }.contains(page.rootElement.getAttribute('show')?.toLowerCase())) {
          continue;
        }
        paragraphs(page);
        line('');
      }
    case 'xlsx':
      final visible = {
        for (final sheet in part(
          'xl/workbook.xml',
        ).descendants.whereType<XmlElement>())
          if (sheet.name.local == 'sheet' &&
              (sheet.getAttribute('state') ?? 'visible') == 'visible')
            sheet.getAttribute('name'),
      };
      for (final sheet in Excel.decodeBytes(bytes).tables.values) {
        if (!visible.contains(sheet.sheetName)) continue;
        if (sheet.maxRows * sheet.maxColumns > 300000 ||
            sheet.maxRows > 20000) {
          throw const FormatException('请拆分过大的工作表');
        }
        line('【${sheet.sheetName}】');
        for (final (index, row) in sheet.rows.indexed) {
          if (sheet.isRowHidden(index)) continue;
          line(
            [
              for (final (column, cell) in row.indexed)
                if (!sheet.isColumnHidden(column))
                  cell?.value is FormulaCellValue
                      ? '[公式]'
                      : cell?.value?.toString() ?? '',
            ].join('\t'),
          );
        }
      }
    default:
      throw const FormatException('不支持的文件类型');
  }
  return output.toString();
}

Future<Memory> importFile(String name, Uint8List bytes) async {
  final ext = name.split('.').last.toLowerCase();
  if (!libraryExtensions.contains(ext) ||
      bytes.isEmpty ||
      bytes.length > maxFileSize) {
    throw const FormatException('请选择支持的文件，最大 10 MB');
  }
  String text;
  try {
    text =
        (ext == 'pdf'
                ? await pdfText(bytes, maxChars: maxText)
                : await compute(_readFile, (ext, bytes)))
            .trim();
  } catch (e) {
    if (e is FormatException && e.message.startsWith(RegExp('[一-龥]'))) rethrow;
    throw const FormatException('文件无法读取，请确认格式、编码或密码');
  }
  if (text.isEmpty || text.contains('\u0000')) {
    throw const FormatException('未发现可读取的正文');
  }
  final title = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return Memory(
    subject: classifyFile(name, text),
    title: title.isEmpty ? name : title,
    body: text,
    date: DateTime.now(),
    source: name,
    fileName: name,
    digest: sha256.convert(bytes).toString(),
    allowed: false,
  );
}
