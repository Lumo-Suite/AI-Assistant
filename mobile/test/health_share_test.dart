import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/family_share.dart';
import 'package:ai_assistant/ledger_delta.dart';
import 'package:ai_assistant/health_share_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only intended sender and recipient can open selected health lines',
    () async {
      final owner = await DeviceKey.create(),
          reader = await DeviceKey.create(),
          other = await DeviceKey.create();
      final summary = HealthSummary('成员甲', ['体检指标 123']);
      final bytes = await summary.seal(owner, reader.public);
      final text = utf8.decode(bytes);
      expect(text, isNot(contains('成员甲')));
      expect(text, isNot(contains('体检指标')));
      final result = await HealthSummary.open(reader, owner.public, bytes);
      expect(result.member, '成员甲');
      expect(result.lines, ['体检指标 123']);
      await expectLater(
        HealthSummary.open(other, owner.public, bytes),
        throwsA(anything),
      );
      await expectLater(
        HealthSummary.open(reader, other.public, bytes),
        throwsFormatException,
      );
      final json = jsonDecode(text);
      final box = base64Decode(json['box']);
      box.last ^= 1;
      json['box'] = base64Encode(box);
      await expectLater(
        HealthSummary.open(
          reader,
          owner.public,
          Uint8List.fromList(utf8.encode(jsonEncode(json))),
        ),
        throwsA(anything),
      );
      expect(() => HealthSummary('成员甲', []), throwsFormatException);
    },
  );
  testWidgets(
    'summary defaults to empty selection, new selection or recipient resets confirmation',
    (t) async {
      final keys = await t.runAsync(
        () async => [
          await DeviceKey.create(),
          await DeviceKey.create(),
          await DeviceKey.create(),
        ],
      );
      await t.pumpWidget(
        MaterialApp(
          home: HealthSharePage(
            device: keys![0],
            member: '甲',
            lines: const ['检查费', '复查'],
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), keys[1].public);
      await t.pumpAndSettle();
      final submit = find.widgetWithText(FilledButton, '导出已选摘要');
      Future<void> tap(String title) async {
        await t.ensureVisible(find.text(title));
        await t.tap(find.text(title));
        await t.pumpAndSettle();
      }

      expect(find.text('甲 · 已选 0 条'), findsOneWidget);
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await tap('检查费');
      await tap('双方已核对指纹');
      expect(t.widget<FilledButton>(submit).onPressed, isNotNull);
      await tap('复查');
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      await tap('双方已核对指纹');
      await t.enterText(find.byType(TextField), keys[2].public);
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
    },
  );
}
