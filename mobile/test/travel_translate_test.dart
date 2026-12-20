import 'package:ai_assistant/travel_translate.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'meeting_test.dart' show FakeSpeech;

void main() {
  const translation = MethodChannel('assistant/translation');
  const ocr = MethodChannel('assistant/receipt');
  late List<MethodCall> calls;
  late FakeSpeech speech;
  late bool partial;
  testWidgets(
    'guide translation requires installed models and rejects a partial second batch',
    (t) async {
      final input = ['a' * 1500, 'b' * 1500, 'c' * 1500];
      var status = 'download';
      var incomplete = true;
      final batches = <int>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(translation, (
        call,
      ) async {
        expect(call.arguments['source'], 'en');
        expect(call.arguments['target'], 'zh');
        if (call.method == 'availability') return status;
        expect(call.method, 'translate');
        final n = (call.arguments['lines'] as List).length;
        batches.add(n);
        if (n == 1 && incomplete) return <String>[];
        return n == 1 ? ['丙'] : ['甲', '乙'];
      });
      await expectLater(translateGuide(input), throwsFormatException);
      expect(batches, isEmpty);
      status = 'installed';
      await expectLater(translateGuide(input), throwsFormatException);
      incomplete = false;
      expect(await translateGuide(input), ['甲', '乙', '丙']);
      expect(batches, [2, 1, 2, 1]);
    },
  );
  Future<void> start(WidgetTester t) async {
    calls = [];
    partial = false;
    speech = FakeSpeech();
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ocr, (call) async {
      calls.add(call);
      return 'みそ汁 500円\n\nお茶 200円';
    });
    messenger.setMockMethodCallHandler(translation, (call) async {
      calls.add(call);
      return partial ? ['味噌汤'] : ['味噌汤 500日元', '茶 200日元'];
    });
    await t.pumpWidget(
      MaterialApp(
        home: TravelTranslate(
          country: 'JP',
          speech: speech,
          image: () async => Uint8List.fromList([1, 2]),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets(
    'offline model check uses language codes only and rechecks after approval',
    (t) async {
      await start(t);
      await t.enterText(find.byType(TextField), '本机草稿');
      var installed = false;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(translation, (
        call,
      ) async {
        calls.add(call);
        expect(call.arguments, {'source': 'ja', 'target': 'zh'});
        if (call.method == 'availability') {
          return installed ? 'installed' : 'download';
        }
        expect(call.method, 'prepare');
        installed = true;
        return true;
      });
      await tap(t, find.text('离线语言包'));
      await tap(t, find.text('暂不下载'));
      expect(calls.single.method, 'availability');
      await tap(t, find.text('离线语言包尚未就绪'));
      await tap(t, find.text('准备语言包'));
      expect(calls.map((c) => c.method), [
        'availability',
        'availability',
        'prepare',
        'availability',
      ]);
      expect(find.text('已可离线翻译'), findsOneWidget);
      await tap(t, find.byTooltip('交换语言'));
      expect(find.text('已可离线翻译'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '本机草稿',
      );
    },
  );
  testWidgets(
    'menu OCR is reviewed before translation and can reverse direction',
    (t) async {
      await start(t);
      await tap(t, find.text('图片'));
      expect(calls.single.method, 'travel');
      expect(calls.single.arguments['language'], 'ja');
      await tap(t, find.text('逐行菜单'));
      await tap(t, find.text('设备翻译'));
      expect(calls.last.arguments, {
        'source': 'ja',
        'target': 'zh',
        'lines': ['みそ汁 500円', 'お茶 200円'],
      });
      expect(find.text('茶 200日元'), findsOneWidget);
      await tap(t, find.byTooltip('交换语言'));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '味噌汤 500日元\n茶 200日元',
      );
      expect(find.byTooltip('复制译文'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('partial translation is rejected and retry uses the same draft', (
    t,
  ) async {
    await start(t);
    await t.enterText(find.byType(TextField), '汤\n茶');
    await tap(t, find.text('逐行菜单'));
    partial = true;
    await tap(t, find.text('设备翻译'));
    expect(find.text('译文不完整，请重试'), findsOneWidget);
    expect(find.byTooltip('复制译文'), findsNothing);
    partial = false;
    await tap(t, find.text('设备翻译'));
    expect(calls.first.arguments, calls.last.arguments);
    expect(find.text('茶 200日元'), findsOneWidget);
    await t.enterText(find.byType(TextField), '新内容');
    await t.pumpAndSettle();
    expect(find.text('茶 200日元'), findsNothing);
  });
  testWidgets(
    'voice starts after consent, returns editable text and never auto translates',
    (t) async {
      await start(t);
      await tap(t, find.text('语音'));
      expect(speech.starts, 0);
      await tap(t, find.text('已获同意，开始'));
      await tap(t, find.text('停止'));
      await tap(t, find.text('使用原文'));
      expect(find.text('小陈负责准备资料'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
}
