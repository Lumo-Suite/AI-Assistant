import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/brief_controls.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/morning.dart';
import 'package:ai_assistant/travel_weather.dart';
import 'package:ai_assistant/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  test(
    'brief snoozes expire independently across midnight and revisions',
    () async {
      final db = TestStore();
      final visibility = BriefVisibility(db);
      final now = DateTime(2026, 12, 31, 23, 30);
      BriefItem item(String version) =>
          BriefItem('合同', version, '私密资料', () async => true);
      await visibility.set(item('a'), BriefChoice.hour, now);
      await visibility.set(item('b'), BriefChoice.tomorrow, now);
      expect(db.rows.single.body, isNot(contains('私密资料')));
      expect(visibility.quiet(item('b'), now), isTrue);
      expect(visibility.quiet(item('c'), now), isFalse);
      final after = BriefVisibility(db);
      final midnight = day(now, 1);
      await after.load(midnight);
      expect(after.quiet(item('b'), midnight), isFalse);
      expect(after.quiet(item('a'), midnight), isTrue);
      expect(
        after.quiet(item('a'), now.add(const Duration(hours: 1))),
        isFalse,
      );
      await after.set(item('a'), BriefChoice.restore, midnight);
      expect(db.rows, isEmpty);
    },
  );

  final today = day(DateTime.now());
  late SharedPreferencesAsync prefs;
  late TestStore records, visibility, morning;
  String? draft;
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    records = TestStore();
    visibility = TestStore();
    morning = TestStore();
    draft = null;
  });

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(320, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                draft = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Brief(
                      agenda: Agenda(prefs),
                      store: records,
                      visibilityStore: visibility,
                      morningStore: morning,
                      save: (_) async => true,
                      edit: (_) async {},
                    ),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tap(t, find.text('打开'));
  }

  Future<void> select(WidgetTester t, String category, String action) async {
    await tap(t, find.byTooltip('$category操作'));
    await tap(t, find.text(action));
  }

  Future<void> finance(int paid) => prefs.setString(
    'personal.ledger.v1',
    jsonEncode(
      Book(
        [],
        {Book.key(today): 50000},
        [
          Position(
            FinanceKind.card,
            '私人卡号',
            3000,
            today,
            paid: paid,
            id: 'test-card',
          ),
          Position(
            FinanceKind.subscription,
            '续费测试',
            100,
            today,
            id: 'test-sub',
          ),
        ],
      ),
    ),
  );

  testWidgets(
    'financial hiding survives reopen but a partial repayment resurfaces',
    (t) async {
      await finance(0);
      await open(t);
      await select(t, '预算', '今天忽略');
      expect(find.textContaining('本月预算余额'), findsNothing);
      await tap(t, find.text('恢复显示'));
      await select(t, '信用卡', '一小时后再显示');
      expect(find.text('私人卡号'), findsNothing);
      expect(find.text('续费测试'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, find.text('打开'));
      expect(find.text('信用卡已暂藏'), findsOneWidget);
      await finance(1000);
      await tap(t, find.byTooltip('刷新'));
      expect(find.text('私人卡号'), findsOneWidget);
      await select(t, '信用卡', '交给电脑助理起草');
      expect(draft, contains('20.00'));
      expect(draft, isNot(contains('私人卡号')));
    },
  );

  testWidgets('recheck ledger lock before handing off budget', (t) async {
    await finance(0);
    await open(t);
    await prefs.setString('personal.ledger.v1', Vault.prefix);
    await select(t, '预算', '交给电脑助理起草');
    expect(draft, isNull);
    expect(find.text('解锁查看财务与邮箱'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'contract revocation blocks stale handoff and parcel stays independent',
    (t) async {
      for (final s in [Subject.contract, Subject.parcel]) {
        records.rows.add(
          Memory(
            subject: s,
            title: s.label,
            body: '保密正文',
            date: today,
            deadlines: [Deadline('核对${s.label}', today)],
          ),
        );
      }
      await open(t);
      await select(t, '订单与物流', '今天忽略');
      expect(records.rows.last.deadlines.single.snoozed, isNull);
      records.rows[0] = records.rows[0].change(allowed: false);
      await select(t, '合同', '交给电脑助理起草');
      expect(draft, isNull);
      expect(find.text('核对合同'), findsNothing);
      await tap(t, find.text('恢复显示'));
      await select(t, '订单与物流', '交给电脑助理起草');
      expect(draft, contains('核对订单与物流'));
      expect(draft, isNot(contains('保密正文')));
    },
  );

  testWidgets('project progress draft omits source body', (t) async {
    records.rows.add(
      Memory(
        subject: Subject.project,
        title: '新项目',
        body: '保密正文',
        date: today,
        deadlines: [Deadline('发版', day(today, 10))],
      ),
    );
    await open(t);
    await tap(t, find.text('进行中项目 · 1'));
    await select(t, '项目进度', '交给电脑助理起草');
    expect(draft, contains('完成 0/1'));
    expect(draft, isNot(contains('保密正文')));
  });

  testWidgets(
    'commute draft omits exact address and tolerates missing forecast',
    (t) async {
      morning.rows.add(
        Morning(
          const City('东京', '日本', 'JP', '', 'Asia/Tokyo', 35, 139),
          commute: Commute('保密地址', 540, 30, 10, {1, 2, 3}),
        ).encode(null),
      );
      await open(t);
      await select(t, '天气与通勤', '交给电脑助理起草');
      expect(draft, contains('暂无今日预报'));
      expect(draft, contains('预计 30 分钟'));
      expect(draft, isNot(contains('保密地址')));
    },
  );
}
