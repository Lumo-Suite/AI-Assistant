import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ai_assistant/library_page.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class TestStore implements MemoryStore {
  List<Memory> rows = [];
  @override
  Future<List<Memory>> read() async => [...rows];
  @override
  Future<void> write(Memory? before, Memory? after) async {
    rows.remove(before);
    if (after != null) rows.add(after);
  }
}

void main() {
  final date = DateTime(2026, 12, 16);
  final records = [
    Memory(
      subject: Subject.hotel,
      title: '东京酒店',
      body: '银座，双床房，禁烟',
      date: date,
      source: '确认邮件',
    ),
    Memory(
      subject: Subject.purchase,
      title: '笔记本电脑保修',
      body: '2028 年 3 月到期',
      date: date,
    ),
    Memory(
      subject: Subject.decision,
      title: '与小陈的合作约定',
      body: '下周二验收',
      reason: '等待供应商反馈',
      date: date,
    ),
    Memory(
      subject: Subject.contract,
      title: '租房合同',
      body: '明年一月到期',
      date: date,
    ),
  ];
  test('four personal questions resolve to source records', () {
    final all = library(memories: records, entries: []);
    for (final (i, q) in [
      '我上次住的酒店是哪家？',
      '笔记本电脑保修什么时候到期？',
      '和小陈的合作约定是什么',
      '租房合同何时到期',
    ].indexed) {
      expect(LibraryQuery(q).search(all).first.memory, records[i]);
    }
    expect(LibraryQuery('供应商').search(all).single.memory, records[2]);
    expect(
      LibraryQuery('', origin: Origin.purchase).search(all).single.id,
      records[1].id,
    );
    expect(LibraryQuery('酒店', start: date, end: date).search(all).length, 1);
    expect(LibraryQuery('', start: day(date, 1)).search(all), isEmpty);
  });
  test('private data excluded at ingestion and query, disabled mail never searchable', () {
    final secret = records.first.change(allowed: false);
    expect(secret.created, records.first.created);
    expect(secret.revision, isNot(records.first.revision));
    final row = Memory.decode(jsonDecode(jsonEncode(secret)));
    expect(row.allowed, isFalse);
    final box = Inbox()
      ..messages['id'] = InboxMessage('id', 'who', 'hotel', 'secret', date);
    expect(
      library(
        memories: [row],
        entries: [],
        mail: {1: (address: 'demo', box: box)},
      ),
      isEmpty,
    );
    expect(
      LibraryQuery('').search([
        Citation(
          Origin.memory,
          'fake',
          date,
          'secret',
          'text',
          '',
          memory: row,
        ),
      ]),
      isEmpty,
    );
    expect(
      () => row.change(subject: Subject.web, source: 'javascript:alert(1)'),
      throwsFormatException,
    );
    expect(
      row
          .change(subject: Subject.web, source: 'https://example.org')
          .link!
          .host,
      'example.org',
    );
  });
  test(
    'email and schedule same ID isolated, dates filter out unknown values',
    () {
      final box = Inbox(enabled: true)
        ..refresh([InboxMessage('same', 'test', '项目', '验收', null)]);
      final all = library(
        memories: [],
        entries: [Entry('项目验收', date, id: 'same')],
        mail: {1: (address: 'demo', box: box)},
      );
      expect(LibraryQuery('项目').search(all), hasLength(2));
      expect(
        LibraryQuery('项目', start: date).search(all).single.origin,
        Origin.agenda,
      );
      expect(
        LibraryQuery('', origin: Origin.mail).search(all).single.account,
        1,
      );
    },
  );
  testWidgets(
    'finance search opt-in expires with the open detail when app hides',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final data = Book([Bill(date, '购物', -1000, '测试隐私流水')], {});
      await SharedPreferencesAsync().setString(
        'personal.ledger.v1',
        jsonEncode(data),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryPage(entries: const [], store: TestStore()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('测试隐私流水'), findsNothing);
      await tester.tap(find.byTooltip('纳入账本与邮件'));
      await tester.pumpAndSettle();
      expect(find.text('部分邮箱暂时无法访问'), findsOneWidget);
      await tester.tap(find.text('测试隐私流水'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('测试隐私流水'), findsNothing);
    },
  );
  testWidgets(
    'phone resolves source revocation, enables citation, and deletes it',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = TestStore()..rows = [records.first];
      await t.pumpWidget(
        MaterialApp(
          home: LibraryPage(entries: const [], store: store),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        if (f.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            f,
            140,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      store.rows = [records.first.change(allowed: false)];
      await tap(find.text('东京酒店'));
      expect(find.text('东京酒店'), findsNothing);
      expect(find.text('来源已删除或不可访问'), findsOneWidget);
      await tap(find.text('管理记忆'));
      await tap(find.text('东京酒店'));
      await tap(find.text('允许检索和引用'));
      await tap(find.text('保存记忆'));
      expect(store.rows.single.allowed, isTrue);
      await tap(find.text('检索资料'));
      await tap(find.text('东京酒店'));
      await tap(find.text('编辑记忆'));
      await tap(find.text('归档'));
      await tap(find.text('保存记忆'));
      expect(store.rows.single.archived, isTrue);
      expect(find.text('东京酒店'), findsNothing);
      await tap(find.text('管理记忆'));
      await tap(find.text('东京酒店'));
      await tap(find.text('归档'));
      await tap(find.text('保存记忆'));
      expect(store.rows.single.archived, isFalse);
      await tap(find.text('检索资料'));
      await tap(find.text('东京酒店'));
      await tap(find.text('编辑记忆'));
      await tap(find.byTooltip('删除记忆'));
      await tap(find.text('确认删除'));
      expect(store.rows, isEmpty);
      expect(find.text('东京酒店'), findsNothing);
    },
  );
}
