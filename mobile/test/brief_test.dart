import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/daily_alert.dart';
import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/main.dart';
import 'package:ai_assistant/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  final now = day(DateTime.now());
  test(
    'upcoming includes overdue and seventh day only for unfinished entries',
    () {
      expect(
        upcoming([
          Entry('out', day(now, 8)),
          Entry('last', day(now, 7)),
          Entry('late', day(now, -5)),
          Entry('done', now, done: true),
        ], now).map((e) => e.title),
        ['late', 'last'],
      );
    },
  );
  test('scheduled time crosses year end and does not repeat immediately', () {
    final end = tz.TZDateTime.utc(2026, 12, 31, 8);
    expect(nextBrief(end, 480), tz.TZDateTime.utc(2027, 1, 1, 8));
    expect(nextBrief(end, 481), tz.TZDateTime.utc(2026, 12, 31, 8, 1));
  });
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  testWidgets('open from home, reschedule late task, undo and complete', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final agenda = Agenda(SharedPreferencesAsync());
    await agenda.replace([Entry('跟进合同', day(now, -2))]);
    await tester.pumpWidget(Assistant(agenda: agenda));
    await tester.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('消息中心'));
    expect(find.text('逾期'), findsOneWidget);
    await tap(find.byTooltip('延后一天'));
    expect(agenda.entries.single.date, day(now, 1));
    await tap(find.text('撤销'));
    expect(agenda.entries.single.date, day(now, -2));
    await tap(find.byType(Checkbox));
    expect(agenda.entries.single.done, isTrue);
    expect(find.text('暂无到期事项'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('refresh removes finance details when protected', (tester) async {
    final prefs = SharedPreferencesAsync();
    await prefs.setString(
      'personal.ledger.v1',
      jsonEncode(
        Book([], {}, [
          Position(FinanceKind.card, '模拟卡', 3000, now),
          Position(FinanceKind.subscription, '暂停服务', 200, now, paused: true),
        ]),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Brief(
          agenda: Agenda(prefs),
          save: (_) async => true,
          edit: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('模拟卡'), findsOneWidget);
    expect(find.text('暂停服务'), findsNothing);
    await prefs.setString('personal.ledger.v1', Vault.prefix);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('模拟卡'), findsNothing);
    expect(find.text('解锁查看财务与邮箱'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
