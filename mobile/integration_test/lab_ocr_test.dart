import 'dart:ui' as ui;

import 'package:ai_assistant/lab_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Future<String> recognize(List<List<String>> table) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
    for (final (row, cells) in table.indexed) {
      for (final (column, cell) in cells.indexed) {
        final painter = TextPainter(
          text: TextSpan(
            text: cell,
            style: const TextStyle(color: Colors.black, fontSize: 56),
          ),
          locale: const Locale('zh'),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(canvas, Offset(60 + column * 390.0, 60 + row * 130.0));
        painter.dispose();
      }
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(table.first.length * 390 + 90, 480);
    picture.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return labText('table.png', png!.buffer.asUint8List());
  }

  testWidgets('native OCR preserves rows across separate lab columns', (
    tester,
  ) async {
    final text = await recognize(const [
      ['项目', '结果', '单位', '参考范围'],
      ['血红蛋白', '155', 'g/L', '115-150'],
      ['血糖', '4.8', 'mmol/L', '3.9-6.1'],
    ]);
    final values = text.split('\n').map(LabValue.parse).whereType<LabValue>();
    expect(values.map((v) => v.line), [
      '血红蛋白 155.0 g/L 115.0 ~ 150.0',
      '血糖 4.8 mmol/L 3.9 ~ 6.1',
    ], reason: text);
  });
  testWidgets(
    'native OCR separates adjacent panels with different reference columns',
    (tester) async {
      final text = await recognize(const [
        ['项目', '结果', '单位', '参考范围', '项目', '结果', '参考范围', '单位'],
        ['血红蛋白', '155', 'g/L', '115-150', '血糖', '4.8', '3.9-6.1', 'mmol/L'],
        ['血红蛋白', '142', 'g/L', '', '', '', '115-150', ''],
      ]);
      expect(text.split('\n').map(LabValue.parse).nonNulls.map((v) => v.line), [
        '血红蛋白 155.0 g/L 115.0 ~ 150.0',
        '血糖 4.8 mmol/L 3.9 ~ 6.1',
      ], reason: text);
    },
  );
}
