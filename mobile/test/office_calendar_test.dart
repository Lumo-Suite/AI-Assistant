import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/meeting.dart';
import 'package:ai_assistant/office_calendar.dart';
import 'package:ai_assistant/office_calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'draft_store.dart';

void main() {
  final date = DateTime(2026, 12, 18);
  final source = CalendarSource('a', '工作', 'Google');
  DateTime time(int h, [int m = 0]) => DateTime(2026, 12, 18, h, m);
  OfficeEvent slot(int h, int until, {bool free = false}) =>
      OfficeEvent(source, '会议', '', time(h), time(until), busy: !free);
  test('busy overlap, adjacent, overnight, nested and free events', () {
    final first = slot(9, 12);
    expect(first.overlaps(first), isFalse);
    expect(first.overlaps(slot(10, 11)), isTrue);
    expect(first.overlaps(slot(12, 13)), isFalse);
    expect(first.overlaps(slot(11, 14, free: true)), isFalse);
    final gaps = openings([
      slot(-1, 10),
      first,
      slot(10, 11),
      slot(14, 15, free: true),
      slot(16, 26),
    ], date);
    expect(gaps, [(start: time(12), end: time(16))]);
    expect(openings([slot(0, 24)], date), isEmpty);
    expect(
      openings([OfficeEvent(source, 'A', '', time(9, 25), time(17, 30))], date),
      [(start: time(17, 30), end: time(18))],
    );
  });
  late bool allowed;
  final calls = <String>[];
  final shared = <dynamic>[];
  setUp(() {
    calls.clear();
    shared.clear();
    allowed = true;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(officeChannel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'access':
              return allowed;
            case 'sources':
              return [
                {'id': 'a', 'name': '工作', 'account': 'Google'},
                {'id': 'b', 'name': '个人', 'account': 'Microsoft 365'},
              ];
            case 'events':
              expect(call.arguments['ids'], ['a']);
              expect(call.arguments['from'], date.millisecondsSinceEpoch);
              expect(call.arguments['to'], day(date, 1).millisecondsSinceEpoch);
              return [
                for (final id in ['a', 'b'])
                  for (final h in [9, 10, 24])
                    {
                      'source': id,
                      'title': '$id 会议 $h',
                      'start': time(h).millisecondsSinceEpoch,
                      'end': time(h + 2).millisecondsSinceEpoch,
                      'busy': true,
                      'all': false,
                      'location': '会议室',
                    },
              ];
            case 'share':
              shared.add(call.arguments);
              return null;
            default:
              throw StateError(call.method);
          }
        });
  });
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('phone reads only chosen calendar and drops data on revocation', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: OfficeCalendarPage(initial: date)));
    await t.pumpAndSettle();
    expect(calls, ['access', 'sources']);
    await tap(t, find.text('工作'));
    await tap(t, find.text('查看当日安排'));
    expect(find.text('a 会议 9'), findsOneWidget);
    expect(find.textContaining('时间冲突'), findsNWidgets(2));
    expect(find.text('b 会议 9'), findsNothing);
    expect(find.text('a 会议 24'), findsNothing);
    expect(find.text('12:00 至 18:00'), findsOneWidget);
    allowed = false;
    await tap(t, find.byTooltip('刷新日历'));
    expect(find.text('未获日历读取权限'), findsOneWidget);
    expect(find.text('a 会议 9'), findsNothing);
    expect(find.text('Google'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'calendar selection returns the displayed day with the matching event',
    (t) async {
      CalendarNote? chosen;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  chosen = await Navigator.push<CalendarNote>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OfficeCalendarPage(initial: date),
                    ),
                  );
                },
                child: const Text('打开日历'),
              ),
            ),
          ),
        ),
      );
      await tap(t, find.text('打开日历'));
      await tap(t, find.text('工作'));
      await tap(t, find.text('查看当日安排'));
      await tap(t, find.byTooltip('追加到会议笔记').first);
      expect(chosen?.date, date);
      expect(chosen?.text, contains('2026-12-18'));
      expect(chosen?.text, contains('a 会议 9'));
      expect(chosen?.text, contains('会议室'));
      expect(chosen?.text, contains('工作'));
    },
  );
  testWidgets('refusing permission preserves the meeting draft', (t) async {
    allowed = false;
    final state = DraftState();
    Future<void> open() => t.pumpWidget(
      MaterialApp(
        home: MeetingPage(
          agenda: Agenda(TestDraft(state)),
          save: (_) async => true,
        ),
      ),
    );
    await open();
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '本机草稿');
    await tap(t, find.byTooltip('会议日历'));
    expect(state.value, contains('本机草稿'));
    await tap(t, find.text('授权读取系统日历'));
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('本机草稿'), findsOneWidget);
    expect(calls, ['access', 'access']);
    await t.pumpWidget(const SizedBox());
    await open();
    await t.pumpAndSettle();
    expect(find.text('本机草稿'), findsOneWidget);
  });
  testWidgets(
    'cancelling the Slack route leaves original meeting notes saved',
    (t) async {
      final state = DraftState();
      await t.pumpWidget(
        MaterialApp(
          home: MeetingPage(
            agenda: Agenda(TestDraft(state)),
            save: (_) async => true,
          ),
        ),
      );
      await t.pumpAndSettle();
      const note = '评审会议\n待办：明天发合同';
      await t.enterText(find.byType(TextField), note);
      await tap(t, find.text('提取纪要'));
      await tap(t, find.byTooltip('分享会议纪要'));
      await tap(t, find.text('群机器人 · Slack · Teams'));
      await tap(t, find.text('飞书'));
      await tap(t, find.text('Slack').last);
      expect(find.text('Incoming Webhook 地址'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(shared, isEmpty);
      expect(find.text(note), findsOneWidget);
      expect(state.value, contains('明天发合同'));
      expect(find.byTooltip('分享会议纪要'), findsOneWidget);
    },
  );
  testWidgets(
    'share preview can cancel or hand the exact text to a selected office app',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => shareOffice(ctx, '会议决定'),
                child: const Text('预览'),
              ),
            ),
          ),
        ),
      );
      await tap(t, find.text('预览'));
      await tap(t, find.text('取消'));
      expect(shared, isEmpty);
      for (final app in const {
        '飞书': 'feishu',
        '钉钉': 'ding',
        '企业微信': 'wecom',
        '系统分享': 'system',
      }.entries) {
        await tap(t, find.text('预览'));
        await tap(t, find.text(app.key));
        expect(shared.last, {'app': app.value, 'text': '会议决定'});
      }
    },
  );
}
