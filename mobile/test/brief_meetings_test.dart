import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief_calendar.dart';
import 'package:ai_assistant/brief_meetings.dart';
import 'package:ai_assistant/office_calendar.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:ai_assistant/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  final source = CalendarSource('a', '工作', '模拟账号');
  final now = DateTime.now();
  late SharedPreferencesAsync prefs;
  late bool allowed;
  late String account;
  late int accesses;
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    allowed = true;
    accesses = 0;
    account = source.account;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(officeChannel, (call) async {
          switch (call.method) {
            case 'access':
              accesses++;
              return allowed;
            case 'sources':
              return [
                {'id': 'a', 'name': source.name, 'account': account},
              ];
            case 'events':
              expect(call.arguments['ids'], ['a']);
              return [
                for (final i in [1, 2])
                  {
                    'source': 'a',
                    'title': '选题讨论$i',
                    'location': '讨论室',
                    'start': day(now).millisecondsSinceEpoch,
                    'end': day(now, 1).millisecondsSinceEpoch,
                    'all': true,
                    'busy': true,
                  },
              ];
            default:
              throw StateError(call.method);
          }
        });
  });
  test(
    'snooze expires after 15 minutes or at midnight without plaintext details',
    () async {
      final e = OfficeEvent(source, '选题讨论', '讨论室', now, day(now, 1));
      final start = DateTime(2026, 12, 31, 9);
      final state = MeetingVisibility(prefs);
      await state.update(e, start);
      final later = MeetingVisibility(prefs);
      await later.read(start);
      expect(later.hidden(e, start.add(const Duration(minutes: 14))), isTrue);
      expect(later.hidden(e, start.add(const Duration(minutes: 15))), isFalse);
      await later.update(e, DateTime(2026, 12, 31, 23, 59));
      expect(later.hidden(e, DateTime(2027)), isFalse);
      await later.update(e, start, ignore: true);
      expect(later.hidden(e, DateTime(2026, 12, 31, 23, 59)), isTrue);
      expect(later.hidden(e, DateTime(2027)), isFalse);
      final stored = await prefs.getString(briefHiddenKey);
      for (final text in [source.account, e.title, e.location]) {
        expect(stored, isNot(contains(text)));
      }
    },
  );

  test('meeting rules distinguish upcoming conflicts and finished meetings without leaking details', () async {
    final today = DateTime(2026, 12, 18, 10);
    DateTime at(int hour) => DateTime(2026, 12, 18, hour);
    final meetings = [
      OfficeEvent(source, '已结束', '', at(8), at(10)),
      OfficeEvent(source, '内部讨论', '', at(9), at(12)),
      OfficeEvent(source, '季度回顾', '', at(11), at(12)),
      OfficeEvent(source, '下午会议', '', at(12), at(13)),
      OfficeEvent(source, '空闲', '', at(12), at(13), busy: false),
      OfficeEvent(source, '明天', '', at(24), at(48), all: true),
    ];
    final agenda = Agenda(prefs);
    final initial = Workflows.load(agenda)
        .put(const Rule(Trigger.meeting))
        .put(const Rule(Trigger.minutes));
    expect(initial.preview(today, null, {}, [], meetings: meetings), isEmpty);
    final rules = initial
        .put(const Rule(Trigger.meeting, calendar: true))
        .put(const Rule(Trigger.minutes, calendar: true));
    final matches = rules.preview(today, null, {}, [], meetings: meetings);
    expect(matches.map((r) => r.trigger), [
      Trigger.minutes,
      Trigger.meeting,
      Trigger.meeting,
    ]);
    expect(matches[1].entry.title, startsWith('11:00 · 时间冲突'));
    expect(matches[2].entry.title, startsWith('12:00 · 核对'));
    expect(matches[1].detail, contains('季度回顾'));
    await rules.execute(agenda, matches);
    final stored = await prefs.getString(Agenda.key);
    expect(stored, isNot(contains('季度回顾')));
    final reopened = Agenda(prefs);
    await reopened.read();
    expect(
      Workflows.load(reopened).preview(today, null, {}, [], meetings: meetings),
      isEmpty,
    );
    for (final r in Workflows.load(reopened).runs) {
      await Workflows.load(reopened).undo(reopened, r);
    }
    expect(reopened.entries, isEmpty);
    expect(
      Workflows.load(reopened).preview(today, null, {}, [], meetings: meetings),
      isEmpty,
    );
    final after = Workflows.load(reopened)
        .preview(at(13), null, {}, [], meetings: meetings);
    expect(after.length, 3);
    expect(after.every((r) => r.trigger == Trigger.minutes), isTrue);
  });

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('home hands just the selected meeting to the desktop draft', (
    t,
  ) async {
    await prefs.setStringList(briefCalendarKey, [sourceKey(source)]);
    await t.pumpWidget(Assistant(agenda: Agenda(prefs)));
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('消息中心'));
    await tap(t, find.byTooltip('会议操作').first);
    await tap(t, find.text('交给电脑助理准备材料'));
    final drafts = t
        .widgetList<TextField>(find.byType(TextField))
        .map((w) => w.controller?.text ?? '');
    final draft = drafts.singleWhere((text) => text.contains('会前材料清单'));
    expect(draft, contains('选题讨论1'));
    expect(draft, contains('时间有冲突'));
    expect(draft, isNot(contains('选题讨论2')));
    await t.pumpWidget(const SizedBox());
  });

  Future<void> show(
    WidgetTester t, {
    GlobalKey<BriefMeetingsState>? key,
  }) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              BriefMeetings(
                key: key,
                agenda: Agenda(prefs),
                save: (_) async => true,
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('phone opt-in, conflict survives ignore, restore and stop', (
    t,
  ) async {
    await show(t);
    expect(accesses, 0);
    for (final text in ['今日会议', '工作', '保存']) {
      await tap(t, find.text(text));
    }
    expect(await prefs.getStringList(briefCalendarKey), [sourceKey(source)]);
    expect(find.textContaining('时间冲突'), findsNWidgets(2));
    await tap(t, find.byTooltip('会议操作').first);
    await tap(t, find.text('今天忽略'));
    expect(find.text('选题讨论1'), findsNothing);
    expect(find.textContaining('时间冲突'), findsOneWidget);
    await tap(t, find.text('恢复显示 1 项'));
    expect(find.text('选题讨论1'), findsOneWidget);
    await tap(t, find.byTooltip('停用简报日历'));
    expect(find.text('选题讨论2'), findsNothing);
    expect(await prefs.getStringList(briefCalendarKey), isNull);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'same native id with a changed account and revoked access clear meetings',
    (t) async {
      await prefs.setStringList(briefCalendarKey, [sourceKey(source)]);
      final key = GlobalKey<BriefMeetingsState>();
      await show(t, key: key);
      expect(find.text('选题讨论1'), findsOneWidget);
      account = '新账号';
      await key.currentState!.load();
      await t.pump();
      expect(find.text('选题讨论1'), findsNothing);
      account = source.account;
      await key.currentState!.load();
      await t.pump();
      expect(find.text('选题讨论1'), findsOneWidget);
      allowed = false;
      await key.currentState!.load();
      await t.pump();
      expect(find.text('选题讨论1'), findsNothing);
      await tap(t, find.byTooltip('停用简报日历'));
      expect(await prefs.getStringList(briefCalendarKey), isNull);
    },
  );
  testWidgets('opening notes appends to existing draft without writing it', (
    t,
  ) async {
    final raw = jsonEncode({'date': '2024-01-03', 'text': '已有草稿'});
    await prefs.setString('meetings.draft.v1', raw);
    await prefs.setStringList(briefCalendarKey, [sourceKey(source)]);
    await show(t);
    await tap(t, find.text('选题讨论1'));
    expect(find.text('选择纪要日期'), findsOneWidget);
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      '已有草稿',
    );
    expect(await prefs.getString('meetings.draft.v1'), raw);
    await tap(t, find.text('沿用草稿 2024-01-03'));
    final text = t.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(text, startsWith('已有草稿\n'));
    expect(text, contains('选题讨论1'));
    expect(await prefs.getString('meetings.draft.v1'), raw);
    expect(t.takeException(), isNull);
  });
}
