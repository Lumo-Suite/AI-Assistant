import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/office.dart';
import 'package:ai_assistant/office_export.dart';
import 'package:archive/archive.dart';
import 'package:excel_community/excel_community.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

Uint8List editPart(
  Uint8List bytes,
  String part,
  void Function(XmlDocument) edit,
) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final xml = XmlDocument.parse(utf8.decode(archive.findFile(part)!.content));
  edit(xml);
  archive.add(ArchiveFile.string(part, xml.toXmlString()));
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sample = Memory(
    subject: Subject.document,
    title: '公开标题',
    date: DateTime(2026),
    body: '公开正文\n内部资料',
  );
  Future<void> check(String ext, Uint8List bytes) async {
    final memory = await importFile('资料.$ext', bytes);
    expect(memory.body, contains('公开正文'));
    expect(memory.body, isNot(contains('内部')));
    expect(memory.allowed, isFalse);
    final enabled = memory.change(allowed: true);
    final records = library(memories: [enabled], entries: []);
    expect(LibraryQuery('内部').search(records), isEmpty);
    expect(LibraryQuery('公开正文').search(records), hasLength(1));
    final exported = await exportDocument(enabled, ext);
    final copy = await importFile('导出.$ext', exported);
    expect(copy.body, isNot(contains('内部')));
  }

  test('Word excludes hidden runs and deleted edits but keeps explicit visible text', () async {
    final bytes = editPart(
      await exportDocument(sample, 'docx'),
      'word/document.xml',
      (doc) {
        final runs = doc.findAllElements('w:r').toList();
        runs.last.children.insert(
          0,
          XmlDocument.parse('<w:rPr><w:vanish/></w:rPr>').rootElement.copy(),
        );
        runs[1].children.insert(
          0,
          XmlDocument.parse('<w:rPr><w:vanish w:val="0"/></w:rPr>').rootElement
              .copy(),
        );
        runs.last.parentElement!.children.add(
          XmlDocument.parse('<w:del><w:r><w:t>内部修订</w:t></w:r></w:del>')
              .rootElement
              .copy(),
        );
      },
    );
    await check('docx', bytes);
  });

  test(
    'Excel excludes hidden rows, columns, hidden and very hidden sheets',
    () async {
      final excel = Excel.createExcel();
      final sheet = excel[excel.getDefaultSheet()!];
      sheet.appendRow([
        TextCellValue('公开正文'),
        TextCellValue('内部列'),
        TextCellValue('末列'),
      ]);
      sheet.appendRow([TextCellValue('内部行')]);
      sheet.setRowHidden(1, true);
      sheet.setColumnHidden(1, true);
      for (final name in ['内部隐藏', '内部保密']) {
        excel[name].appendRow([TextCellValue('内部资料')]);
      }
      final bytes = editPart(
        Uint8List.fromList(excel.encode()!),
        'xl/workbook.xml',
        (doc) {
          final sheets = doc.findAllElements('sheet').toList();
          sheets[1].setAttribute('state', 'hidden');
          sheets[2].setAttribute('state', 'veryHidden');
        },
      );
      await check('xlsx', bytes);
      expect((await importFile('表格.xlsx', bytes)).body, contains('末列'));
    },
  );

  test('PowerPoint excludes hidden slides and hidden shapes', () async {
    final deck = sample.change(
      body: ['公开正文', for (var i = 1; i < 25; i++) '内部资料$i'].join('\n'),
    );
    var bytes = await exportDocument(deck, 'pptx');
    bytes = editPart(bytes, 'ppt/slides/slide1.xml', (doc) {
      for (final p
          in doc
              .findAllElements('a:p')
              .where((p) => p.innerText.contains('内部'))
              .toList()) {
        p.remove();
      }
    });
    bytes = editPart(
      bytes,
      'ppt/slides/slide2.xml',
      (doc) => doc.rootElement.setAttribute('show', '0'),
    );
    bytes = editPart(
      bytes,
      'ppt/slides/slide3.xml',
      (doc) =>
          doc.findAllElements('p:cNvPr').last.setAttribute('hidden', 'true'),
    );
    await check('pptx', bytes);
  });
}
