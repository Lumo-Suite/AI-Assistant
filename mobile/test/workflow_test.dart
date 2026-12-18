import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/automation.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/vault.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:ai_assistant/workflow_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class TestRecords implements MemoryStore {
  final rows = <Memory>[];
  int reads = 0;
  @override
  Future<List<Memory>> read() async {
    reads++;
    return rows.toList();
  }

  @override
  Future<void> write(Memory? before, Memory? after) =>
      throw UnsupportedError('read only');
}

class FailOnce extends Agenda {
  FailOnce(super.preferences);
  bool fail = true;
  @override
  Future<void> replace(
    List<Entry> next, {
    Map<String, dynamic>? automation,
  }) async {
    if (fail) {
      fail = false;
      throw StateError('disk');
    }
    await super.replace(next, automation: automation);
  }
}

void main() {
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  final today = day(DateTime.now());
  testWidgets('editing a disabled linked rule preserves both settings', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final agenda = Agenda(SharedPreferencesAsync());
    agenda.workflows = Workflows.load(agenda)
        .put(const Rule(Trigger.parcel, active: false, records: true))
        .toJson();
    await t.pumpWidget(
      MaterialApp(
        home: WorkflowPage(agenda: agenda, records: TestRecords()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('购物物流 · 手动'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).last, '核对取件');
    final save = find.text('保存规则');
    await t.ensureVisible(save);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pumpAndSettle();
    final rule = Workflows.load(agenda).rules[Trigger.parcel]!;
    expect(rule.task, '核对取件');
    expect(rule.active, isFalse);
    expect(rule.records, isTrue);
    expect(t.takeException(), isNull);
  });
  Memory reminder(
    Subject subject, {
    bool allowed = true,
    bool archived = false,
  }) => Memory(
    subject: subject,
    title: '私密标题',
    body: '私密正文',
    date: today,
    allowed: allowed,
    archived: archived,
    deadlines: [
      Deadline('私密提醒', day(today, 7)),
      Deadline('尚早', day(today, 8)),
      Deadline('已完成', today).finish(today),
      Deadline('稍后', today).defer(day(today, 1)),
    ],
  );
  test('linked reminders require explicit consent, honor privacy and stay undone after replay', () async {
    final records = TestRecords();
    records.rows.addAll([
      reminder(Subject.passport),
      reminder(Subject.parcel),
      reminder(Subject.purchase),
      reminder(Subject.passport, allowed: false),
      reminder(Subject.purchase, archived: true),
      reminder(Subject.family),
    ]);
    final agenda = Agenda(SharedPreferencesAsync());
    Future<int> check() => autoRun(
      agenda,
      ready: () => true,
      accounts: () async => [],
      records: records,
    );
    final old = Workflows.load(agenda)
        .put(const Rule(Trigger.passport, automatic: true));
    agenda.workflows = old.toJson();
    expect(await check(), 0);
    expect(records.reads, 0);
    agenda.workflows = old
        .put(const Rule(Trigger.passport, automatic: true, records: true))
        .put(const Rule(Trigger.parcel, automatic: true, records: true))
        .toJson();
    expect(await check(), 3);
    expect(await check(), 0);
    expect(
      agenda.entries.where((e) => e.title == Trigger.passport.title).length,
      1,
    );
    expect(jsonEncode(agenda.workflows), isNot(contains('私密')));
    for (final item in Workflows.load(agenda).runs) {
      await Workflows.load(agenda).undo(agenda, item);
    }
    expect(agenda.entries, isEmpty);
    expect(await check(), 0);
  });
  testWidgets('record revoked while preview is open cannot create a task', (
    t,
  ) async {
    final records = TestRecords()..rows.add(reminder(Subject.passport));
    final agenda = Agenda(SharedPreferencesAsync());
    await t.pumpWidget(
      MaterialApp(
        home: WorkflowPage(agenda: agenda, records: records),
      ),
    );
    await t.enterText(find.byType(TextField), '护照提醒');
    for (final f in [
      find.byTooltip('新建规则'),
      find.text('关联档案提醒'),
      find.text('保存规则'),
      find.text('预览并执行'),
    ]) {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }
    expect(find.textContaining('私密提醒'), findsOneWidget);
    records.rows.clear();
    await t.tap(find.text('添加 1 项待办'));
    await t.pumpAndSettle();
    expect(agenda.entries, isEmpty);
    expect(find.text('档案提醒已变化，请重新预览'), findsOneWidget);
  });
  final book = Book(
    [
      Bill(
        today,
        '其他',
        -150000,
        'private',
        voucher: Voucher('X', today, 'private'),
      ),
      Bill(DateTime(today.year, today.month - 1), '工资', 100000, 'pay'),
    ],
    {},
    [
      Position(FinanceKind.card, 'card', 10000, today),
      Position(FinanceKind.subscription, 'sub', 2000, today),
    ],
  );
  for (final pause in [true, false]) {
    testWidgets(
      'stale preview rejects entire batch after ${pause ? "mail pause" : "repayment"}',
      (t) async {
        final prefs = SharedPreferencesAsync();
        final agenda = Agenda(prefs);
        final mail = MailProgress((
          'test.invalid',
          'test@test.invalid',
          'test',
        ));
        mail.inbox.setEnabled(true);
        mail.inbox.refresh([
          InboxMessage('1:5', 'test', '构建失败', 'test', today),
        ]);
        await prefs.setString('personal.ledger.v1', jsonEncode(book));
        agenda.workflows = Workflows.load(agenda)
            .put(const Rule(Trigger.build))
            .put(const Rule(Trigger.card))
            .toJson();
        await t.pumpWidget(
          MaterialApp(
            home: WorkflowPage(
              agenda: agenda,
              accounts: () async => [(id: 1, progress: mail)],
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('预览并执行'));
        await t.pumpAndSettle();
        if (pause) {
          mail.paused = true;
        } else {
          final card = book.positions.first;
          await prefs.setString(
            'personal.ledger.v1',
            jsonEncode(
              Book(book.items, {}, [
                card.pay(card.outstanding),
                book.positions.last,
              ]),
            ),
          );
        }
        await t.tap(find.text('添加 2 项待办'));
        await t.pumpAndSettle();
        expect(agenda.entries, isEmpty);
        expect(Workflows.load(agenda).runs, isEmpty);
        expect(find.textContaining('请重新预览'), findsOneWidget);
      },
    );
  }
  test('automatic action rechecks a lock during mailbox fetch', () async {
    final prefs = SharedPreferencesAsync();
    final agenda = Agenda(prefs);
    await prefs.setString('personal.ledger.v1', jsonEncode(book));
    agenda.workflows = Workflows.load(agenda)
        .put(const Rule(Trigger.card, automatic: true))
        .toJson();
    expect(
      await autoRun(
        agenda,
        ready: () => true,
        accounts: () async {
          await prefs.setString('personal.ledger.v1', Vault.prefix);
          return [];
        },
      ),
      0,
    );
    expect(agenda.entries, isEmpty);
  });
  final box = Inbox(enabled: true)
    ..refresh([
      InboxMessage(
        '1:5',
        'private',
        '航班 酒店 会议邀请 会议纪要 物流 构建失败 护照到期',
        'private',
        today,
      ),
    ]);
  for (final t in Trigger.values) {
    test('${t.name} replays, undoes once and survives restart', () async {
      final prefs = SharedPreferencesAsync();
      final agenda = Agenda(prefs);
      final old = Entry('legacy', today);
      await prefs.setString(Agenda.key, jsonEncode([old]));
      await agenda.read();
      var rules = Workflows.load(agenda).put(Rule(t));
      final runs = rules.preview(today, book, {1: box}, agenda.entries);
      expect(runs, hasLength(1));
      expect(runs.single.entry.title, isNot(contains('private')));
      expect(runs.single.detail, isNotEmpty);
      expect(jsonEncode(runs), isNot(contains('private')));
      await rules.execute(agenda, [...runs, ...runs]);
      final restored = Agenda(prefs);
      await restored.read();
      rules = Workflows.load(restored);
      expect(rules.preview(today, book, {1: box}, restored.entries), isEmpty);
      expect(restored.entries.length, 2);
      await rules.undo(restored, rules.runs.single);
      expect(restored.entries.single.id, old.id);
      expect(
        Workflows.load(restored)
            .preview(today, book, {1: box}, restored.entries),
        isEmpty,
      );
    });
  }
  test(
    'failed write retries, protected edits and disabled conditions',
    () async {
      final agenda = FailOnce(SharedPreferencesAsync());
      final r = Rule.suggest('消费满 500 元提醒我');
      expect(r.threshold, 50000);
      final rules = Workflows.load(agenda).put(r);
      expect(rules.put(r.enabled(false)).preview(today, book, {}, []), isEmpty);
      expect(rules.preview(today, null, {}, []), isEmpty);
      final next = rules.preview(today, book, {}, []);
      await expectLater(rules.execute(agenda, next), throwsStateError);
      expect(agenda.entries, isEmpty);
      await rules.execute(agenda, next);
      final saved = Workflows.load(agenda);
      await agenda.replace([agenda.entries.first.toggle()]);
      await expectLater(
        saved.undo(agenda, saved.runs.first),
        throwsFormatException,
      );
      expect(agenda.entries.single.done, isTrue);
    },
  );
  test('automatic execution honors consent, retry, edits and lock', () async {
    final prefs = SharedPreferencesAsync();
    final agenda = FailOnce(prefs);
    final rules = Workflows.load(agenda)
        .put(const Rule(Trigger.large, automatic: true))
        .put(const Rule(Trigger.report));
    agenda.workflows = rules.toJson();
    await prefs.setString('personal.ledger.v1', jsonEncode(book));
    Future<int> check() =>
        autoRun(agenda, ready: () => true, accounts: () async => []);
    expect(await check(), -1);
    expect((await failures(agenda)).single, contains('日程写入失败'));
    expect(agenda.entries, isEmpty);
    expect(await check(), 1);
    expect(await check(), 0);
    expect(agenda.entries.single.title, Trigger.large.title);
    final another = Agenda(prefs)..workflows = rules.toJson();
    expect(
      await autoRun(
        another,
        ready: () => true,
        accounts: () async {
          await another.replace([Entry('手动', today)]);
          return [];
        },
      ),
      0,
    );
    expect(another.entries.single.title, '手动');
    await prefs.setString('personal.ledger.v1', Vault.prefix);
    expect(
      await autoRun(
        another,
        ready: () => true,
        accounts: () async => fail('locked data'),
      ),
      0,
    );
  });
  testWidgets(
    'phone previews and adds a local reminder only after confirmation',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final prefs = SharedPreferencesAsync();
      final agenda = Agenda(prefs);
      await prefs.setString('personal.ledger.v1', jsonEncode(book));
      await t.pumpWidget(MaterialApp(home: WorkflowPage(agenda: agenda)));
      await t.enterText(find.byType(TextField), '消费 500 元');
      await t.tap(find.byTooltip('新建规则'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存规则'));
      await t.pumpAndSettle();
      await t.tap(find.text('预览并执行'));
      await t.pumpAndSettle();
      expect(agenda.entries, isEmpty);
      await t.tap(find.text('添加 1 项待办'));
      await t.pumpAndSettle();
      expect(agenda.entries.single.title, Trigger.large.title);
      await t.tap(find.byTooltip('撤销待办'));
      await t.pumpAndSettle();
      expect(agenda.entries, isEmpty);
    },
  );
}
