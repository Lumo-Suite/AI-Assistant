import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/care.dart';
import 'package:ai_assistant/health_access.dart';
import 'package:ai_assistant/health_gate.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/lab_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'deadline_test.dart' show PrivateFiles;
import 'knowledge_test.dart' show TestStore;

class DelayedFiles extends PrivateFiles {
  final bytes = Completer<Uint8List>();
  final started = Completer<void>();
  @override
  Future<Uint8List> original(Memory memory) {
    started.complete();
    return bytes.future;
  }
}

void main() {
  const name = '家人甲', password = 'sample password 123';
  final note = Care(CareKind.note, '就诊记录甲', name, DateTime(2026)).record();
  final other = Care(CareKind.note, '就诊记录乙', '乙', DateTime(2025)).record();
  final report = LabReport.create(
    owner: name,
    date: DateTime(2026),
    file: 'private.txt',
    bytes: utf8.encode('fixture'),
    text: '血红蛋白 151 g/L 115~150',
  );

  test('member password limits writes, attachments and late reads, then can be removed', () async {
    final db = TestStore();
    final locks = HealthLocks(store: db);
    final public = await locks.open();
    final care = TestStore()..rows = [note, other];
    final files = DelayedFiles()..rows = [report];
    expect(await public.plans(care).read(), hasLength(2));
    await locks.protect(' $name ', password, () => true);
    expect(db.rows.single.body, isNot(contains(password)));
    expect(db.rows.single.allowed, isFalse);
    expect(await public.plans(care).read(), [other]);
    expect(await public.reports(files).read(), isEmpty);
    await expectLater(
      public.plans(care).write(note, null),
      throwsFormatException,
    );
    await expectLater(
      public.plans(care).write(null, note),
      throwsFormatException,
    );
    await expectLater(
      public.reports(files).original(report),
      throwsFormatException,
    );
    await expectLater(
      public.reports(files).attach(report, Uint8List(1)),
      throwsFormatException,
    );
    await expectLater(
      locks.open(name: name, password: 'bad-password'),
      throwsFormatException,
    );
    final access = await HealthLocks(store: db)
        .open(name: name, password: password);
    expect(await access.plans(care).read(), [note]);
    await expectLater(
      access.plans(care).write(other, null),
      throwsFormatException,
    );
    expect(await access.reports(files).read(), [report]);
    final pending = access.reports(files).original(report);
    await files.started.future;
    access.close();
    files.bytes.complete(Uint8List(10));
    await expectLater(pending, throwsFormatException);
    await expectLater(access.removePassword(), throwsFormatException);
    final fresh = await locks.open(name: name, password: password);
    await fresh.removePassword();
    expect(await public.plans(care).read(), [note, other]);
    await expectLater(fresh.reports(files).read(), throwsFormatException);
  });

  testWidgets(
    'locked member is hidden across all entry points and unreadable policy fails closed',
    (t) async {
      final db = TestStore()
        ..rows = [
          Memory(
            subject: Subject.family,
            title: name,
            date: DateTime(2026),
            body: base64Encode(Uint8List(48)),
          ),
        ];
      final care = TestStore()..rows = [note, other];
      final files = PrivateFiles()..rows = [report];
      Future<void> start(HealthSection section) async {
        await t.pumpWidget(
          MaterialApp(
            home: HealthGate(
              section,
              key: UniqueKey(),
              locks: HealthLocks(store: db),
              care: care,
              labs: files,
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      for (final section in [
        HealthSection.plans,
        HealthSection.labs,
        HealthSection.history,
      ]) {
        await start(section);
        expect(find.text(name), findsOneWidget);
        await t.tap(find.text('未加锁的成员'));
        await t.pumpAndSettle();
        expect(find.textContaining('就诊记录甲'), findsNothing);
        expect(find.textContaining('private.txt'), findsNothing);
        expect(find.text(name), findsNothing);
        if (section == HealthSection.plans) {
          expect(find.textContaining('就诊记录乙'), findsOneWidget);
        }
        if (section == HealthSection.labs) {
          expect(find.text('暂无报告'), findsOneWidget);
        }
      }
      db.rows = [note];
      await start(HealthSection.plans);
      expect(find.textContaining('设置读取失败'), findsOneWidget);
      expect(find.textContaining('就诊记录乙'), findsNothing);
    },
  );
}
