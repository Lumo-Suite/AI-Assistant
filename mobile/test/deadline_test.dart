import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/memory_editor.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'knowledge_test.dart' show TestStore;

class PrivateFiles extends TestStore implements FileMemoryStore {
  int reads = 0;
  @override
  Future<Uint8List> original(Memory memory) async {
    reads++;
    throw StateError('unexpected read');
  }

  @override
  Future<void> attach(Memory memory, Uint8List bytes, {Memory? before}) =>
      throw UnsupportedError('test');
}

void main() {
  final now = day(DateTime.now());
  final passport = Deadline('核对护照', day(now, 180), lead: 180);
  test('monthly reminders preserve month end across snooze and restart', () {
    final first = Deadline(
      '物业费',
      DateTime(2026, 1, 31),
      period: RepeatPeriod.monthly,
    );
    final second = first
        .defer(DateTime(2026, 2, 2))
        .finish(DateTime(2026, 2, 2));
    expect(second.due, DateTime(2026, 2, 28));
    expect(second.alert, DateTime(2026, 2, 21));
    final saved = Deadline.decode(jsonDecode(jsonEncode(second)));
    expect(saved.lastFinished, DateTime(2026, 2, 2));
    expect(saved.finish(DateTime(2026, 2, 22)).due, DateTime(2026, 3, 31));
    expect(saved.finish(DateTime(2027, 3, 31)).due, DateTime(2027, 4, 30));
    expect(Deadline.decode(passport.toJson()).period, RepeatPeriod.once);
  });
  final source = Memory(
    title: '证件',
    body: '有效期',
    date: now,
    subject: Subject.passport,
    allowed: true,
    deadlines: [passport],
  );
  test(
    'leap day birthday advances once and resurfaces only at the next alert',
    () {
      final birthday = Deadline(
        '生日',
        DateTime(2024, 2, 29),
        period: RepeatPeriod.yearly,
      );
      final next = birthday.finish(DateTime(2024, 2, 28));
      expect(next.due, DateTime(2025, 2, 28));
      final record = source.change(deadlines: [next]);
      expect(dueRecords([record], DateTime(2024, 2, 29)), isEmpty);
      expect(dueRecords([record], next.alert).single.item, next);
      expect(next.finish(DateTime(2027, 3, 1)).due, DateTime(2028, 2, 29));
    },
  );
  test(
    'sensitive categories default to private on creation and reclassification',
    () {
      final m = Memory(
        subject: Subject.visa,
        date: now,
        title: '签证',
        body: '证件资料',
      );
      expect(m.allowed, isFalse);
      expect(source.change(subject: Subject.identity).allowed, isFalse);
      expect(source.change(subject: Subject.passport).allowed, isTrue);
    },
  );
  test('lead, snooze, date replacement, archived, deletion and legacy', () {
    final record = Memory.decode(jsonDecode(jsonEncode(source)));
    expect(dueRecords([record], day(now, -1)), isEmpty);
    expect(dueRecords([record], now).single.item.due, day(now, 180));
    final delayed = record.change(deadlines: [passport.defer(day(now, 1))]);
    expect(dueRecords([delayed], now), isEmpty);
    expect(dueRecords([delayed], day(now, 1)).single.item.due, passport.due);
    expect(
      dueRecords([
        record.change(deadlines: [Deadline('核对护照', day(now, 300))]),
      ], now),
      isEmpty,
    );
    expect(
      dueRecords([
        record.change(allowed: false),
        record.change(archived: true),
      ], now),
      isEmpty,
    );
    expect(dueRecords([], now), isEmpty);
    expect(
      Memory.decode(source.toJson()..remove('deadlines')).deadlines,
      isEmpty,
    );
    expect(
      () => source.change(deadlines: [passport, passport]),
      throwsFormatException,
    );
  });
  test('private expiry alerts opt in independently and cannot feed search or automation', () {
    final rules = Workflows(
      {},
      [],
    ).put(const Rule(Trigger.passport, records: true));
    for (final s in Subject.values.where((s) => s.protectedFile)) {
      final m = source.change(subject: s, allowed: false, reminderOnly: true);
      final saved = Memory.decode(jsonDecode(jsonEncode(m)));
      expect(dueRecords([saved], now), hasLength(1));
      expect(library(memories: [saved], entries: []), isEmpty);
      expect(rules.preview(now, null, {}, [], records: [saved]), isEmpty);
      expect(dueRecords([saved.change(archived: true)], now), isEmpty);
      expect(saved.change(subject: Subject.document).reminderOnly, isFalse);
      expect(saved.change(allowed: true).reminderOnly, isFalse);
      expect(
        saved.change(deadlines: [passport.finish(now)]).reminderOnly,
        isTrue,
      );
    }
    expect(
      Memory.decode(jsonDecode(jsonEncode(source.change(allowed: false))))
          .reminderOnly,
      isFalse,
    );
  });
  testWidgets(
    'private reminder shows no record details and remains private on snooze',
    (t) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final store = TestStore()
        ..rows = [
          source.change(
            allowed: false,
            reminderOnly: true,
            title: 'secret name',
            deadlines: [Deadline('secret action', now)],
          ),
        ];
      await t.pumpWidget(
        MaterialApp(
          home: Brief(
            agenda: Agenda(SharedPreferencesAsync()),
            store: store,
            save: (_) async => true,
            edit: (_) async {},
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('护照 · 私密提醒'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      await t.tap(find.byTooltip('明天再提醒'));
      await t.pumpAndSettle();
      expect(store.rows.single.reminderOnly, isTrue);
      expect(dueRecords(store.rows, now), isEmpty);
      expect(dueRecords(store.rows, day(now, 1)), hasLength(1));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'cancel cleartext export before opening the encrypted attachment',
    (t) async {
      final files = PrivateFiles();
      final m = Memory(
        subject: Subject.insurance,
        title: '保单',
        body: '到期日期',
        date: now,
        fileName: 'policy.pdf',
        digest: 'a' * 64,
        deadlines: [passport],
      );
      await t.pumpWidget(
        MaterialApp(
          home: MemoryEditor(record: m, files: files, save: (_, next) async {}),
        ),
      );
      await t.tap(find.byTooltip('导出文件'));
      await t.pumpAndSettle();
      await t.tap(find.text('另存原件'));
      await t.pumpAndSettle();
      expect(find.text('另存未加密原件？'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(files.reads, 0);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets('one reminder can be snoozed without affecting a second one', (
    t,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final store = TestStore()
      ..rows = [
        source.change(deadlines: [passport, Deadline('签证续期', now)]),
      ];
    await t.pumpWidget(
      MaterialApp(
        home: Brief(
          agenda: Agenda(SharedPreferencesAsync()),
          store: store,
          save: (_) async => true,
          edit: (_) async {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('签证续期'), findsOneWidget);
    await t.tap(find.byTooltip('明天再提醒').first);
    await t.pumpAndSettle();
    expect(find.text('签证续期'), findsNothing);
    expect(store.rows.single.deadlines.last.due, now);
    expect(store.rows.single.deadlines.last.alert, day(now, 1));
    expect(find.text('核对护照'), findsOneWidget);
    await t.tap(find.byType(Checkbox));
    await t.pumpAndSettle();
    expect(store.rows.single.deadlines.first.completed, isNotNull);
    expect(find.text('暂无到期事项'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
