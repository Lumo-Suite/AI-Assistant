import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/brief_mail.dart';
import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:ai_assistant/vault.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late SharedPreferencesAsync prefs;
  late MailProgress work, other;
  final first = InboxMessage(
    '1:1',
    '同事',
    '合同截止',
    '请回复',
    DateTime(2026, 1, 1),
    draft: '本地草稿',
  );
  final second = InboxMessage('1:1', '客服', '配送', '请确认', DateTime(2026, 1, 2));
  List<MailAccount> accounts() => [
    (id: 1, progress: work),
    (id: 2, progress: other),
  ];
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    work = MailProgress(('test.invalid', 'work@test.invalid', 'demo'));
    other = MailProgress(('test.invalid', 'other@test.invalid', 'demo'));
    work.inbox.setEnabled(true);
    other.inbox.setEnabled(true);
    work.inbox.refresh([first]);
    other.inbox.refresh([second]);
  });

  test(
    'priority first, only enabled active accounts and unreplied messages',
    () {
      expect(mailNotices(accounts()).map((r) => r.account), [1, 2]);
      other.paused = true;
      expect(mailNotices(accounts()).single.account, 1);
      work.inbox.messages[first.key] = first.review(
        draft: '',
        replied: true,
        follow: false,
        star: true,
      );
      expect(mailNotices(accounts()), isEmpty);
      work.inbox.setEnabled(false);
      expect(mailNotices(accounts()), isEmpty);
    },
  );

  test('snooze survives refresh, expiry and legacy decoding', () {
    final until = DateTime.now().add(const Duration(hours: 1));
    expect(
      InboxMessage.decode(jsonDecode(jsonEncode(first))).briefUntil,
      isNull,
    );
    work.inbox.messages[first.key] = first.setBriefUntil(until);
    work.inbox.refresh([first]);
    final saved = MailProgress.decode(jsonDecode(jsonEncode(work)))
        .inbox
        .messages[first.key]!;
    expect(saved.hiddenInBrief(DateTime.now()), isTrue);
    expect(saved.hiddenInBrief(until), isFalse);
    expect(saved.draft, first.draft);
  });

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> show(WidgetTester t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Brief(
          agenda: Agenda(prefs),
          save: (_) async => true,
          edit: (_) async {},
          accounts: () async => accounts(),
          saveMail: (id, before, after) async {
            expect(id, 1);
            expect(before, work.inbox.messages[first.key]);
            work.inbox.messages[first.key] = after;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('合同截止'), findsNothing);
    await tap(t, find.text('重要与待回复 · 2'));
    await tap(t, find.text('合同截止'));
    expect(find.text('请回复'), findsOneWidget);
  }

  testWidgets('phone snooze, restore and replied are isolated by account', (
    t,
  ) async {
    await show(t);
    await tap(t, find.byTooltip('一小时后再显示'));
    expect(find.text('已延后 1 封'), findsOneWidget);
    expect(other.inbox.messages[first.key]!.briefUntil, isNull);
    await tap(t, find.text('查看已延后邮件'));
    await tap(t, find.text('合同截止'));
    await tap(t, find.byTooltip('恢复显示'));
    expect(work.inbox.messages[first.key]!.briefUntil, isNull);
    if (find.byTooltip('标记已回复').evaluate().isEmpty) {
      await tap(t, find.text('合同截止'));
    }
    await tap(t, find.byTooltip('标记已回复'));
    expect(work.inbox.messages[first.key]!.replied, isTrue);
    expect(work.inbox.messages[first.key]!.draft, '本地草稿');
    expect(find.text('重要与待回复 · 1'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('locking before an action prevents handing off old content', (
    t,
  ) async {
    await show(t);
    await prefs.setString('personal.ledger.v1', Vault.prefix);
    await tap(t, find.byTooltip('交给电脑助理起草回复'));
    expect(find.text('请回复'), findsNothing);
    expect(find.text('解锁查看财务与邮箱'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('pause hides preview and removes account from brief', (t) async {
    await show(t);
    work.paused = true;
    syncChanged.value++;
    await t.pumpAndSettle();
    expect(find.text('合同截止'), findsNothing);
    expect(find.text('重要与待回复 · 1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
