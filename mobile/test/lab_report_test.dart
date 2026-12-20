import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/lab_report.dart';
import 'package:ai_assistant/lab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'deadline_test.dart' show PrivateFiles;

void main() {
  test(
    'report streams enforce actual size and stop after member lock',
    () async {
      final chunk = Uint8List.fromList([1, 2]);
      expect(
        await readLabFile(Stream.fromIterable([chunk, chunk]), () => true),
        [1, 2, 1, 2],
      );
      await expectLater(
        readLabFile(const Stream.empty(), () => true),
        throwsFormatException,
      );
      await expectLater(
        readLabFile(
          Stream.fromIterable([chunk, Uint8List(10 * 1024 * 1024)]),
          () => true,
        ),
        throwsFormatException,
      );
      var checks = 0;
      await expectLater(
        readLabFile(
          Stream.fromIterable([chunk, chunk, chunk]),
          () => ++checks == 1,
        ),
        throwsFormatException,
      );
      expect(checks, 2);
    },
  );
  LabReport report(int year, String member, String line) => LabReport(
    LabReport.create(
      owner: member,
      date: DateTime(year, 1, 1),
      file: 'test.txt',
      bytes: utf8.encode(line),
      text: line,
    ),
  );
  test('reference range boundaries, malformed text, duplicate checks', () {
    expect(LabValue.parse('流量 4.5 L/min 4-5')!.unit, 'L/min');
    expect(
      LabValue.checked(
        '维生素 B 12 500.0 pg/mL 200.0 ~ 800.0',
        stored: true,
      ).single.name,
      '维生素 B 12',
    );
    expect(LabValue.parse('血红蛋白 115 g/L 115~150')!.outside, isFalse);
    expect(LabValue.parse('血红蛋白 150 g/L 115-150')!.outside, isFalse);
    expect(LabValue.parse('血红蛋白 151 ↑ g/L 115～150')!.outside, isTrue);
    expect(LabValue.parse('白细胞 3.2 10^9/L 3.5-9.5')!.outside, isTrue);
    expect(LabValue.parse('血红蛋白 151 115~150'), isNull);
    expect(LabValue.parse('血红蛋白 151 2 115~150'), isNull);
    expect(LabValue.parse('血红蛋白 151 g/L 150~115'), isNull);
    expect(LabValue.parse('血红蛋白 < 5 g/L 115~150'), isNull);
    expect(
      () => LabValue.checked('血红蛋白 151 g/L 115~150\n血红蛋白 153 g/L 115~150'),
      throwsFormatException,
    );
  });
  test('layout sorts columns without joining adjacent incomplete rows', () {
    final text = labRows([
      ['g/L', 90, 12, 12],
      ['血红蛋白', 10, 10, 10],
      ['151', 60, 9, 10],
      ['115-150', 130, 23, 10],
    ]);
    expect(text, '血红蛋白 151 g/L\n115-150');
    expect(text.split('\n').map(LabValue.parse).nonNulls, isEmpty);
  });
  testWidgets('small screen filters people and shows original lab ranges', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = PrivateFiles()
      ..rows = [
        report(2026, '本人', '血红蛋白 151 g/L 115~150').record,
        report(2025, '本人', '血红蛋白 13 g/dL 11.5~15').record,
        report(2025, '家人', '血红蛋白 108 g/L 110~150').record,
      ];
    await tester.pumpWidget(MaterialApp(home: LabPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.textContaining('家人 · '), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本人').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('家人 · '), findsNothing);
    await tester.tap(find.textContaining('本人 · 2026'));
    await tester.pumpAndSettle();
    expect(find.textContaining('专业医务人员复核'), findsOneWidget);
    await tester.tap(find.textContaining('历年记录 · 1 次'));
    await tester.pumpAndSettle();
    expect(find.textContaining('单位不同，未换算'), findsOneWidget);
    expect(find.textContaining('11.5 ~ 15.0 g/dL'), findsOneWidget);
    expect(find.textContaining('108.0'), findsNothing);
    expect(store.reads, 0);
    expect(tester.takeException(), isNull);
  });
  test('two panels never combine incomplete rows and a new header resets the layout', () {
    final rows = [
      ['项目', '结果', '单位', '参考范围', '项目', '结果', '参考范围', '单位'],
      ['血红蛋白', '155', 'g/L', '115-150', '血糖', '4.8', '3.9-6.1', 'mmol/L'],
      ['血红蛋白', '155', 'g/L', '', '', '', '115-150', ''],
      ['检验项目', '结果', '单位', '', '', '', '', '参考范围'],
      ['血红蛋白', '142', 'g/L', '', '', '', '', '115-150'],
    ];
    final lines = labRows([
      for (final (y, row) in rows.indexed)
        for (final (x, text) in row.indexed)
          if (text.isNotEmpty) [text, x * 50, y * 20, 10],
    ]).split('\n');
    expect(lines.map(LabValue.parse).nonNulls.map((v) => v.line), [
      '血红蛋白 155.0 g/L 115.0 ~ 150.0',
      '血糖 4.8 mmol/L 3.9 ~ 6.1',
      '血红蛋白 142.0 g/L 115.0 ~ 150.0',
    ]);
  });
  test('latest comparable past result only, isolated by person and unit', () {
    final current = report(2026, 'A', '血红蛋白 151 g/L 115~150');
    final rows = [
      report(2022, 'A', '血红蛋白 140 g/L 115~150'),
      report(2023, 'A', '血红蛋白 139 g/L 115~150'),
      report(2024, 'A', '血红蛋白 13 g/dL 11.5~15'),
      report(2025, 'B', '血红蛋白 120 g/L 115~150'),
      report(2027, 'A', '血红蛋白 147 g/L 115~150'),
    ];
    expect(current.previous(current.values.single, rows)!.value.value, 139);
    expect(current.previous(current.values.single, rows.skip(2)), isNull);
    expect(current.record.allowed, isFalse);
    expect(current.record.digest, hasLength(64));
  });
  test('read UTF-8 report and reject unsupported file format', () async {
    final bytes = utf8.encode('血红蛋白 151 g/L 115~150');
    expect(LabValue.checked(await labText('a.txt', bytes)).single.value, 151);
    await expectLater(labText('a.exe', bytes), throwsFormatException);
  });
  test('result flags and alternate lab table layouts retain ranges', () {
    for (final s in [
      '1 血红蛋白 151 ↑ 115～150 g/L',
      '血红蛋白 151H g/L 115 - 150',
      '血红蛋白\t151\tg/L\t115 ~ 150',
      '血红蛋白 151 g/L 115-150 ↑',
    ]) {
      expect(
        LabValue.parse(s)?.line,
        '血红蛋白 151.0 g/L 115.0 ~ 150.0',
        reason: s,
      );
    }
    expect(
      LabValue.parse('Mean cell volume 82.4 fL 80.0–100.0')?.name,
      'Mean cell volume',
    );
    for (final s in [
      '血红蛋白 < 5 115-150 g/L',
      '血红蛋白 151 ↓ g/L 115-150',
      '血红蛋白 151 152 g/L 115-150',
      '血红蛋白 151 g/L 150-115',
      '血红蛋白 151 115-150 120',
      '血红蛋白 151 g/L <150',
    ]) {
      expect(LabValue.parse(s), isNull, reason: s);
    }
  });
  test(
    'history keeps original units and avoids ambiguous same-day baselines',
    () {
      final current = report(2026, 'A', '血红蛋白 151 g/L 115~150');
      final values = [
        report(2023, 'A', '血红蛋白 140 g/L 115~150'),
        report(2024, 'A', '血红蛋白 13 g/dL 11.5~15'),
        report(2025, 'A', '血红蛋白 132 g/L 115~150'),
        report(2025, 'A', '血红蛋白 139 g/L 110~155'),
        report(2025, 'B', '血红蛋白 109 g/L 115~150'),
        report(2027, 'A', '血红蛋白 111 g/L 115~150'),
      ];
      final v = current.values.single;
      expect(current.history(v, values).map((e) => e.value.unit), [
        'g/L',
        'g/L',
        'g/dL',
        'g/L',
      ]);
      expect(current.previous(v, values), isNull);
    },
  );
}
