import 'dart:io';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/office_export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('macOS independently renders synthetic exports', () async {
    final dir = await Directory.systemTemp.createTemp('assistant-office-');
    final sample = Memory(
      subject: Subject.document,
      title: '项目 & <书面记录>',
      date: DateTime(2026, 12, 18),
      body: [
        '东京出差 & A<B',
        '=SUM(1,2)\t金额',
        for (var i = 1; i <= 35; i++) '第$i行',
      ].join('\n'),
    );
    try {
      for (final ext in exportExtensions) {
        final file = File('${dir.path}/test.$ext');
        await file.writeAsBytes(await exportDocument(sample, ext));
        {
          final desktop = await Process.run('node', [
            '--input-type=module',
            '-e',
            "import { readDocument } from '../desktop/store.mjs';"
                "process.stdout.write(await readDocument(process.argv[1]));",
            file.path,
          ]);
          expect(desktop.exitCode, 0, reason: desktop.stderr);
          expect(desktop.stdout, contains('项目 & <书面记录>'), reason: ext);
          expect(desktop.stdout, contains('东京出差 & A<B'), reason: ext);
          expect(desktop.stdout, contains('=SUM(1,2)'), reason: ext);
          expect(desktop.stdout, contains('第35行'), reason: ext);
        }
        if (ext == 'docx') {
          final parsed = await Process.run('/usr/bin/textutil', [
            '-convert',
            'txt',
            '-stdout',
            file.path,
          ]);
          expect(parsed.exitCode, 0, reason: parsed.stderr);
          expect(parsed.stdout, contains('东京出差 & A<B'));
          expect(parsed.stdout, contains('第35行'));
        }
        final thumb = await Process.run('/usr/bin/qlmanage', [
          '-t',
          '-s',
          '1024',
          '-o',
          dir.path,
          file.path,
        ]);
        expect(thumb.exitCode, 0, reason: thumb.stderr);
        final image = File('${file.path}.png');
        expect(await image.length(), greaterThan(2048), reason: ext);
        stdout.writeln('$ext · ${await image.length()} bytes');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isMacOS);
}
