import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/dictation.dart';
import 'package:ai_assistant/meeting.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'draft_store.dart';

class RetryDraft extends SharedPreferencesAsync {
  final responses = <String?>[
    null,
    '{"text":"原有草稿","date":"2026-12-18"}',
  ].iterator;
  @override
  Future<String?> getString(String key) async {
    if (!responses.moveNext() || responses.current == null) {
      throw StateError('locked');
    }
    return responses.current;
  }
}

class FakeSpeech implements MeetingSpeech {
  int starts = 0, cancels = 0;
  bool denied = false;
  late void Function(String) result;
  late void Function(String?) end;
  @override
  Future<void> start(
    void Function(String) words,
    void Function(String?) onEnd,
  ) async {
    starts++;
    end = onEnd;
    result = words;
    if (denied) {
      end('无权限');
      return;
    }
    result('小陈负责准备资料');
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> stop() async {
    end(null);
  }
}

void main() {
  Future<void> openDraft(WidgetTester t, TestDraft store) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.push<void>(
                ctx,
                MaterialPageRoute(
                  builder: (_) => MeetingPage(
                    agenda: Agenda(store),
                    save: (_) async => true,
                  ),
                ),
              ),
              child: const Text('会议'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('会议'));
    await t.pumpAndSettle();
  }

  testWidgets('inactive flushes latest edit and clear waits for slow save', (
    t,
  ) async {
    final store = DraftState();
    await openDraft(t, TestDraft(store));
    await t.enterText(find.byType(TextField), '初稿');
    await t.enterText(find.byType(TextField), '终稿');
    expect(store.attempts, 0);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(jsonDecode(store.value!)['text'], '终稿');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    store.wait = Completer<void>();
    await t.enterText(find.byType(TextField), '待清除');
    await t.pump(const Duration(seconds: 1));
    expect(store.attempts, 2);
    await t.tap(find.byTooltip('清除草稿'));
    await t.pumpAndSettle();
    await t.tap(find.text('确认清除'));
    await t.pump();
    store.wait!.complete();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(store.value, isNull);
    expect(find.text('草稿已清除'), findsOneWidget);
  });
  testWidgets(
    'failed save keeps editing available and exit retries latest revision',
    (t) async {
      final store = DraftState()..fail = true;
      await openDraft(t, TestDraft(store));
      await t.enterText(find.byType(TextField), '修改');
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('草稿保存失败，请重试'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.text('继续编辑'));
      await t.pumpAndSettle();
      expect(find.text('修改'), findsOneWidget);
      store.fail = false;
      await t.enterText(find.byType(TextField), '修改后');
      await t.pump();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('会议'), findsOneWidget);
      expect(jsonDecode(store.value!)['text'], '修改后');
    },
  );
  testWidgets(
    'draft retry preserves old notes and appends the calendar entry once',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: MeetingPage(
            agenda: Agenda(RetryDraft()),
            save: (_) async => true,
            initialNote: '评审会议',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('草稿读取失败'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      IconButton button(String label) => t.widget<IconButton>(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == label),
      );
      expect(button('保存本机草稿').onPressed, isNull);
      expect(button('清除草稿').onPressed, isNull);
      await t.tap(find.text('重新读取草稿'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '原有草稿\n评审会议',
      );
      expect(button('保存本机草稿').onPressed, isNotNull);
    },
  );
  setUp(
    () => SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty(),
  );
  test(
    'minutes recognize and deduplicate, flag conflicting and invalid dates',
    () {
      final m = Minutes(
        '决定：启用新仓库\n1. 行动项：小李明天提交报告\n任务：张三负责下周一部署\nTODO: 2028-02-29前检查证书\n跟进：客户确认\n待办：2027-02-29 核实\n任务：今天或明天开会\n待办：客户确认',
        DateTime(2026, 12, 18),
        [Entry('小李提交报告', DateTime(2026, 12, 19, 10))],
      );
      expect(m.decisions, {'决定：启用新仓库'});
      expect(m.tasks.map((t) => t.date), [
        DateTime(2026, 12, 21),
        DateTime(2028, 2, 29),
        DateTime(2026, 12, 18),
      ]);
      expect(m.undated.single, m.tasks.last.id);
      expect(m.warnings, hasLength(2));
    },
  );
  test('weekly and monthly boundaries respect year transition', () {
    final entries = [
      Entry('a', DateTime(2026, 12, 27)),
      Entry('b', DateTime(2026, 12, 28)),
      Entry('c', DateTime(2027, 1, 3), done: true),
      Entry('d', DateTime(2027, 1, 4)),
    ];
    final anchor = DateTime(2027, 1, 1);
    final weekly = workReport(entries, Period.weekly, anchor);
    expect(weekly, contains('2026-12-28 至 2027-01-03'));
    expect(weekly, contains('计划 2 项 · 已完成 1 项'));
    expect(workReport(entries, Period.monthly, anchor), contains('计划 2 项'));
    expect(workReport(entries, Period.daily, anchor), contains('计划 0 项'));
  });
  testWidgets(
    'phone restores notes and retries failed save without duplicates',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final a = Agenda(SharedPreferencesAsync());
      int calls = 0;
      Future<void> open() async {
        await t.pumpWidget(
          MaterialApp(
            home: MeetingPage(
              agenda: a,
              save: (next) async {
                if (calls++ == 0) throw StateError('failed');
                await a.replace(next);
                return true;
              },
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await open();
      const notes = '结论：通过\n行动项：明天汇报\n待办：约会议室';
      await t.enterText(find.byType(TextField), notes);
      await tap(find.byTooltip('保存本机草稿'));
      await t.pumpWidget(const SizedBox());
      await open();
      expect(find.text(notes), findsOneWidget);
      await tap(find.text('提取纪要'));
      await tap(find.text('加入日程 · 1 项'));
      expect(a.entries, isEmpty);
      await tap(find.text('加入日程 · 1 项'));
      expect(a.entries.single.title, '汇报');
      await tap(find.text('提取纪要'));
      expect(find.text('加入日程 · 0 项'), findsOneWidget);
    },
  );
  for (final mode in ['cancel', 'deny', 'accept', 'background']) {
    testWidgets('speech consent and lifecycle $mode', (t) async {
      final speech = FakeSpeech()..denied = mode == 'deny';
      String? saved;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await showDialog<String>(
                    context: ctx,
                    builder: (_) => Dictation(speech: speech),
                  );
                },
                child: const Text('测试'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('测试'));
      await t.pumpAndSettle();
      expect(speech.starts, 0);
      if (mode == 'cancel') {
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
        expect(speech.starts, 0);
        return;
      }
      await t.tap(find.text('已获同意，开始'));
      await t.pumpAndSettle();
      expect(speech.starts, 1);
      if (mode == 'deny') {
        expect(find.text('无权限'), findsOneWidget);
        await t.tap(find.text('丢弃'));
      } else if (mode == 'background') {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pumpAndSettle();
        expect(speech.cancels, 1);
        speech.result('late result');
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        expect(find.text('late result'), findsNothing);
        await t.tap(find.text('丢弃'));
      } else {
        await t.tap(find.text('停止'));
        await t.pumpAndSettle();
        await t.tap(find.text('追加到笔记'));
      }
      await t.pumpAndSettle();
      expect(saved, mode == 'accept' ? '小陈负责准备资料' : null);
    });
  }
}
