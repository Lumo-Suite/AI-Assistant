import 'dart:convert';

import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/lab_report.dart';
import 'package:ai_assistant/medical_history.dart';
import 'package:ai_assistant/health_share_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  testWidgets(
    'medical history isolates members and years, clears after hiding',
    (tester) async {
      final care = TestStore()
        ..rows = [
          Care(CareKind.note, '复查记录', '本人', DateTime(2026)).record(),
          Care(
            CareKind.expense,
            '检查费',
            '本人',
            DateTime(2026),
            cents: 1999,
          ).record(),
          Care(
            CareKind.expense,
            '挂号费',
            '本人',
            DateTime(2025),
            cents: 901,
          ).record(),
          Care(
            CareKind.expense,
            '药费',
            '家人',
            DateTime(2024),
            cents: 1234,
          ).record(),
          Care(CareKind.water, '饮水', '本人', DateTime(2026)).record(),
        ];
      final labs = TestStore()
        ..rows = [
          LabReport.create(
            owner: '本人',
            date: DateTime(2026, 1, 2),
            file: 'sample.txt',
            bytes: utf8.encode('test'),
            text: '血红蛋白 151 g/L 115~150',
          ),
        ];
      await tester.pumpWidget(
        MaterialApp(
          home: MedicalHistory(care: care, labs: labs),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('复查记录'), findsNothing);
      Future<void> select<T>(String value) async {
        await tester.tap(find.byType(DropdownButton<T>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(value).last);
        await tester.pumpAndSettle();
      }

      await select<String>('本人');
      expect(find.text('医疗费用 · ¥29.00'), findsOneWidget);
      expect(find.text('饮水'), findsNothing);
      expect(find.text('药费'), findsNothing);
      await select<int>('2026 年');
      expect(find.text('医疗费用 · ¥19.99'), findsOneWidget);
      expect(find.text('复查记录'), findsOneWidget);
      expect(find.text('挂号费'), findsNothing);
      await tester.tap(find.byTooltip('分享健康摘要'));
      await tester.pumpAndSettle();
      final share = tester.widget<HealthSharePage>(
        find.byType(HealthSharePage),
      );
      expect(share.member, '本人');
      expect(share.lines, hasLength(3));
      expect(share.lines.join(), contains('血红蛋白'));
      for (final excluded in ['sample.txt', '家人', '药费', '挂号费', '饮水']) {
        expect(share.lines.join(), isNot(contains(excluded)));
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('sample.txt'));
      await tester.pumpAndSettle();
      expect(find.textContaining('专业医务人员复核'), findsOneWidget);
      await select<String>('家人');
      expect(find.text('医疗费用 · ¥12.34'), findsOneWidget);
      expect(find.text('sample.txt'), findsNothing);
      expect(find.text('复查记录'), findsNothing);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
        await tester.pumpAndSettle();
      }
      expect(find.text('药费'), findsNothing);
      expect(find.text('选择成员'), findsOneWidget);
    },
  );
  testWidgets(
    'corrupt lab rows prevent a partial medical timeline and allow retry',
    (tester) async {
      final care = TestStore()
        ..rows = [Care(CareKind.note, '复查', '本人', DateTime(2026)).record()];
      final labs = TestStore()..rows = [...care.rows];
      await tester.pumpWidget(
        MaterialApp(
          home: MedicalHistory(care: care, labs: labs),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选择成员'), findsNothing);
      labs.rows.clear();
      await tester.tap(find.textContaining('档案读取失败'));
      await tester.pumpAndSettle();
      expect(find.text('选择成员'), findsOneWidget);
    },
  );
}
