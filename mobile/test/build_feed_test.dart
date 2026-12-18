import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/automation.dart';
import 'package:ai_assistant/build_feed.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:ai_assistant/workflow_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late BuildFeed feed;
  late Agenda agenda;
  late DateTime now;
  const rule = Rule(Trigger.build, remoteBuilds: true, automatic: true);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    agenda = Agenda(SharedPreferencesAsync());
    agenda.workflows = Workflows.load(agenda).put(rule).toJson();
    feed = BuildFeed();
    now = DateTime.now();
  });
  Map<String, dynamic> job(
    String id, {
    String status = '构建失败',
    String target = 'ios',
    bool executed = true,
  }) => {
    'type': 'build',
    'status': status,
    'taskId': id,
    'target': target,
    'ended': now.millisecondsSinceEpoch,
    'steps': [if (executed) 'private step'],
    'verification': 'private log',
  };
  Map<String, dynamic> report(List<Map<String, dynamic>> jobs) => {
    'personal': false,
    'project': 'private project',
    'recent': jobs,
  };
  Future<int> check() => autoRun(
    agenda,
    ready: () => true,
    accounts: () async => [],
    builds: feed,
  );
  test('latest executed per target, independent devices, stale and personal results', () {
    final state = report([
      job('denied', executed: false),
      job('cancel', status: '已取消'),
      job('a'),
      job('b'),
      job('c', target: 'android'),
    ]);
    expect(feed.update('1', state, now), isTrue);
    expect(feed.update('1', state, now), isFalse);
    feed.update('2', state, now);
    expect(feed.active(now).map((f) => f.id).toSet(), hasLength(4));
    feed.update('1', report([job('ok', status: '构建通过'), job('a')]), now);
    expect(feed.active(now), hasLength(2));
    feed.update('1', {...state, 'personal': true}, now);
    expect(feed.active(now), hasLength(2));
    expect(feed.active(now.add(const Duration(seconds: 20))), isEmpty);
    feed.disconnect('2');
    expect(feed.active(now), isEmpty);
  });
  test('linked builds require consent and survive replay and undo without private data', () async {
    feed.update('private device', report([job('private task')]), now);
    final old = rule.toJson()..remove('remoteBuilds');
    agenda.workflows = Workflows.load(agenda).put(Rule.decode(old)).toJson();
    expect(await check(), 0);
    agenda.workflows = Workflows.load(agenda).put(rule.enabled(false)).toJson();
    expect(await check(), 0);
    agenda.workflows = Workflows.load(agenda).put(rule).toJson();
    expect(await check(), 1);
    expect(agenda.entries.single.title, contains('iOS'));
    expect(
      await agenda.preferences.getString(Agenda.key),
      isNot(contains('private')),
    );
    await agenda.read();
    expect(await check(), 0);
    final rules = Workflows.load(agenda);
    await rules.undo(agenda, rules.runs.single);
    expect(await check(), 0);
    expect(agenda.entries, isEmpty);
    feed.update('private device', report([job('other')]), DateTime.now());
    expect(await check(), 1);
    expect(jsonEncode(agenda.workflows), isNot(contains('private')));
  });
  test('unavailable mail does not suppress a paired build failure', () async {
    feed.update('d', report([job('a')]), now);
    Future<int> attempt() => autoRun(
      agenda,
      ready: () => true,
      accounts: () async => throw StateError('sensitive account'),
      builds: feed,
    );
    expect(await attempt(), 1);
    expect(agenda.entries.single.title, contains('iOS'));
    expect((await failures(agenda)).single, endsWith('邮箱摘要暂不可用'));
    expect(await attempt(), 0);
    expect(agenda.entries, hasLength(1));
  });
  testWidgets(
    'phone enables linked builds and rejects disconnected confirmation',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      agenda.workflows = {};
      feed.update('d', report([job('a')]), now);
      await t.pumpWidget(
        MaterialApp(
          home: WorkflowPage(agenda: agenda, builds: feed),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await t.enterText(find.byType(TextField), '构建失败');
      await tap(find.byTooltip('新建规则'));
      await tap(find.text('关联配对电脑的构建结果'));
      await tap(find.text('保存规则'));
      await tap(find.text('预览并执行'));
      expect(find.textContaining('private project'), findsOneWidget);
      expect(find.textContaining('private log'), findsNothing);
      feed.disconnect('d');
      await tap(find.text('添加 1 项待办'));
      expect(agenda.entries, isEmpty);
      expect(find.text('构建或提醒已变化，请重新预览'), findsOneWidget);
      feed.update('d', report([job('a')]), DateTime.now());
      await tap(find.text('预览并执行'));
      await tap(find.text('添加 1 项待办'));
      expect(agenda.entries, hasLength(1));
      await tap(find.byTooltip('撤销待办'));
      expect(agenda.entries, isEmpty);
    },
  );
}
