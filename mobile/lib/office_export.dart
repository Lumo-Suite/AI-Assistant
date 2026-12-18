import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:excel_community/excel_community.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

import 'knowledge.dart';

const exportExtensions = ['docx', 'xlsx', 'pptx', 'pdf'];

Future<Uint8List> exportDocument(Memory memory, String ext) async {
  if (!exportExtensions.contains(ext)) throw const FormatException('格式不支持');
  final asset = switch (ext) {
    'pptx' => 'blank.pptx',
    'pdf' => 'NotoSansSC-Regular.ttf',
    _ => null,
  };
  final data = asset == null
      ? null
      : await rootBundle.load('assets/office/$asset');
  return compute(_generate, (ext, memory.title, memory.body, data));
}

List<String> _wrap(String s, int chars) {
  final lines = <String>[];
  for (final line in const LineSplitter().convert(s)) {
    final runes = line.runes.toList();
    if (runes.isEmpty) lines.add('');
    for (var i = 0; i < runes.length; i += chars) {
      lines.add(String.fromCharCodes(runes, i, min(i + chars, runes.length)));
    }
  }
  return lines;
}

Future<Uint8List> _generate((String, String, String, ByteData?) args) async {
  final (ext, title, body, data) = args;
  if (RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]').hasMatch('$title$body')) {
    throw const FormatException('包含不支持的控制字符');
  }
  if (ext == 'pdf') {
    final font = pw.Font.ttf(data!);
    final doc = pw.Document(title: title);
    final lines = [
      ..._wrap(title, 24),
      '',
      ..._wrap(body.replaceAll('\t', '    '), 38),
    ];
    if (lines.length > 4500) throw const FormatException('请将 PDF 拆分为 150 页以内');
    for (var i = 0; i < lines.length; i += 30) {
      final page = lines.skip(i).take(30).join('\n');
      doc.addPage(
        pw.Page(
          build: (_) => pw.Text(
            page,
            style: pw.TextStyle(font: font, fontSize: 11, lineSpacing: 4),
          ),
        ),
      );
    }
    return doc.save();
  }
  if (ext == 'xlsx') {
    final excel = Excel.createExcel();
    final sheet = excel[excel.getDefaultSheet()!];
    sheet.setColumnWidth(0, 48);
    for (final row in [title, ...const LineSplitter().convert(body)]) {
      final cells = row.split('\t');
      if (cells.length > 256 ||
          cells.any((c) => c.length > 32767) ||
          sheet.maxRows >= 20000) {
        throw const FormatException('行列或单元格过长，请拆分表格');
      }
      sheet.appendRow(cells.map((c) => TextCellValue(c)).toList());
    }
    return Uint8List.fromList(excel.encode()!);
  }
  final zip = data == null
      ? Archive()
      : ZipDecoder().decodeBytes(Uint8List.sublistView(data));
  void put(String path, String content) =>
      zip.add(ArchiveFile.string(path, content));
  String read(String path) => utf8.decode(zip.findFile(path)!.content);
  const rel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const ns = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const mime = 'application/vnd.openxmlformats-officedocument';
  const esc = HtmlEscape(HtmlEscapeMode.element);
  if (ext == 'docx') {
    put(
      '[Content_Types].xml',
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="$mime.wordprocessingml.document.main+xml"/></Types>',
    );
    put(
      '_rels/.rels',
      '<Relationships xmlns="$ns"><Relationship Id="rId1" Type="$rel/officeDocument" Target="word/document.xml"/></Relationships>',
    );
    final paragraphs = [title, ...const LineSplitter().convert(body)].indexed
        .map(
          (row) =>
              '<w:p><w:r>${row.$1 == 0 ? '<w:rPr><w:b/><w:sz w:val="32"/></w:rPr>' : ''}<w:t xml:space="preserve">${esc.convert(row.$2)}</w:t></w:r></w:p>',
        )
        .join();
    put(
      'word/document.xml',
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$paragraphs<w:sectPr/></w:body></w:document>',
    );
  } else {
    final lines = [
      ..._wrap(title, 25),
      '',
      ..._wrap(body.replaceAll('\t', '  '), 25),
    ];
    if (lines.length > 2000) throw const FormatException('演示文稿过长，请拆分导出');
    final slides = StringBuffer(),
        types = StringBuffer(),
        links = StringBuffer();
    for (var i = 0; i < lines.length; i += 10) {
      final n = i ~/ 10 + 1;
      final text = lines
          .skip(i)
          .take(10)
          .indexed
          .map(
            (row) =>
                '<a:p><a:r><a:rPr lang="zh-CN" sz="2200" b="${i + row.$1 == 0 ? 1 : 0}"><a:solidFill><a:srgbClr val="17394B"/></a:solidFill></a:rPr><a:t>${esc.convert(row.$2)}</a:t></a:r></a:p>',
          )
          .join();
      slides.write('<p:sldId id="${255 + n}" r:id="slide$n"/>');
      types.write(
        '<Override PartName="/ppt/slides/slide$n.xml" ContentType="$mime.presentationml.slide+xml"/>',
      );
      links.write(
        '<Relationship Id="slide$n" Type="$rel/slide" Target="slides/slide$n.xml"/>',
      );
      put(
        'ppt/slides/_rels/slide$n.xml.rels',
        '<Relationships xmlns="$ns"><Relationship Id="rId1" Type="$rel/slideLayout" Target="../slideLayouts/slideLayout7.xml"/></Relationships>',
      );
      put(
        'ppt/slides/slide$n.xml',
        '''<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>
<p:sp><p:nvSpPr><p:cNvPr id="2" name="Text"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>
<p:spPr><a:xfrm><a:off x="580000" y="630000"/><a:ext cx="8000000" cy="5500000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>
<p:txBody><a:bodyPr><a:normAutofit/></a:bodyPr><a:lstStyle/>$text</p:txBody></p:sp></p:spTree></p:cSld></p:sld>''',
      );
    }
    const pres = 'ppt/presentation.xml',
        rels = 'ppt/_rels/presentation.xml.rels',
        ct = '[Content_Types].xml';
    put(
      pres,
      read(pres)
          .replaceFirst('<p:sldSz', '<p:sldIdLst>$slides</p:sldIdLst><p:sldSz'),
    );
    put(
      rels,
      read(rels).replaceFirst('</Relationships>', '$links</Relationships>'),
    );
    put(ct, read(ct).replaceFirst('</Types>', '$types</Types>'));
  }
  return ZipEncoder().encodeBytes(zip);
}
