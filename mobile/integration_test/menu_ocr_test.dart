import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<Uint8List> menuImage(String language, String line) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);
  final painter = TextPainter(
    text: TextSpan(
      text: line,
      style: const TextStyle(color: Colors.black, fontSize: 64),
    ),
    locale: Locale(language),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, const Offset(64, 100));
  painter.dispose();
  final picture = recorder.endRecording();
  final image = await picture.toImage(1280, 300);
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('assistant/receipt');
  testWidgets('native bill image keeps date and decimal amount', (
    tester,
  ) async {
    final bytes = await menuImage('zh', '2026-12-18   支付  128.50');
    final text = await channel.invokeMethod<String>('read', bytes);
    expect(text, contains('2026-12-18'));
    expect(text, contains('128.50'));
  });
  testWidgets(
    'native language pack availability without downloading or sending text',
    (tester) async {
      const translation = MethodChannel('assistant/translation');
      final status = await translation.invokeMethod<String>('availability', {
        'source': 'en',
        'target': 'zh',
      });
      expect(status, isIn(['installed', 'download', 'unsupported']));
      debugPrint('Native English to Chinese model status: $status');
    },
  );
  for (final entry in const {
    'en': 'Tomato soup',
    'zh': '番茄炒蛋',
    'ja': '野菜カレー',
    'ko': '비빔밥',
    'fr': 'Soupe de tomates',
    'de': 'Kartoffelsuppe',
    'it': 'Pasta al pomodoro',
    'es': 'Sopa de tomate',
  }.entries) {
    testWidgets('native menu OCR ${entry.key} retains dish and price', (
      tester,
    ) async {
      final bytes = await menuImage(entry.key, '${entry.value}   128');
      final text = await channel.invokeMethod<String>('travel', {
        'bytes': bytes,
        'language': entry.key,
      });
      String normalize(String s) =>
          s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      expect(normalize(text!), contains(normalize(entry.value)));
      expect(text, contains('128'));
    });
  }
}
