import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/inbox.dart';
import 'package:ai_assistant/inbox_page.dart';
import 'package:ai_assistant/mail_reply.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:enough_mail/mime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final m = InboxMessage(
    '1:1',
    'demo',
    'Flight delayed',
    'Please confirm',
    DateTime(2026, 12, 17),
  );
  test(
    'messages classify locally and keep draft across replay and mailbox reset',
    () {
      final p = MailProgress(('test.invalid', 'user', 'test'));
      p.inbox.refresh([m]);
      expect(p.inbox.messages, isEmpty);
      p.inbox.setEnabled(true);
      final updated = m.review(
        draft: 'test',
        replied: false,
        follow: true,
        star: false,
      );
      p.inbox.refresh([updated]);
      p.inbox.refresh([m]);
      final saved = MailProgress.decode(jsonDecode(jsonEncode(p)));
      final old = saved.inbox.messages.values.single;
      expect(old.group, MailGroup.travel);
      expect(old.draft, 'test');
      expect(old.pending, isTrue);
      expect(old.priority, isFalse);
      saved.inbox.refresh([InboxMessage('2:1', 'other', 'new', '', null)]);
      expect(saved.inbox.messages.length, 2);
      expect(saved.inbox.messages['2:1']!.draft, isEmpty);
      saved.inbox.setEnabled(false);
      expect(saved.inbox.messages, isEmpty);
      expect(jsonDecode(jsonEncode(saved)), isNot(contains('inbox')));
    },
  );
  test('attachment without body does not consume subsequent fetch slots', () {
    final raw = MimeMessage.parseFromText(
      'Subject: report\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment\r\n\r\nabc',
    );
    final header = InboxMessage.read(3, 2, raw, body: false);
    final full = InboxMessage.read(3, 2, raw);
    expect(header.bodyRead, isFalse);
    expect(full.preview, isEmpty);
    final box = Inbox(enabled: true)..refresh([full]);
    final saved = Inbox.decode(jsonDecode(jsonEncode(box)))..refresh([header]);
    expect(saved.messages.values.single.bodyRead, isTrue);
  });
  test('MIME preview omits script, honors header only', () {
    final raw = MimeMessage.parseFromText(
      'From: demo@example.invalid\r\nSubject: meeting\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n<script>hidden</script><b>please reply</b>',
    );
    final read = InboxMessage.read(2, 7, raw);
    expect(read.preview, 'please reply');
    expect(read.pending, isTrue);
    expect(read.group, MailGroup.work);
    expect(InboxMessage.read(2, 7, raw, body: false).preview, isEmpty);
  });
  test('reply targets must be unambiguous and mailto fields stay separated', () {
    MimeMessage message(String to) => MimeMessage.parseFromText(
      'From: original@example.invalid\r\nReply-To: $to\r\nSubject: sample\r\n\r\nhello',
    );
    final target = ReplyTarget.read(
      message('Team <support+sales@example.invalid>'),
    );
    expect(target.from, 'original@example.invalid');
    final link = target.compose('Project & time\nnext', '确认 + #?&bcc=none');
    expect(link.scheme, 'mailto');
    expect(link.path, 'support+sales@example.invalid');
    expect(link.queryParameters, {
      'subject': 'Re: Project & time next',
      'body': '确认 + #?&bcc=none',
    });
    expect(
      () =>
          ReplyTarget.read(message('one@example.invalid, two@example.invalid')),
      throwsFormatException,
    );
    expect(() => target.compose('test', '很' * 4000), throwsFormatException);
  });
  testWidgets(
    'phone separately confirms handoff, saves before opening and never marks as sent',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final p = MailProgress((
        'test.invalid',
        'local@example.invalid',
        'unused',
      ));
      p.inbox.setEnabled(true);
      p.inbox.refresh([m]);
      var saves = 0;
      final opened = <Uri>[];
      await t.pumpWidget(
        MaterialApp(
          home: InboxPage(
            accounts: [(id: 1, progress: p)],
            replyTarget: (id, key) async =>
                const ReplyTarget('from@example.invalid', 'to@example.invalid'),
            save: (id, before, after) async {
              if (++saves == 1) throw StateError('offline');
            },
            compose: (uri) async {
              opened.add(uri);
              return opened.length == 2;
            },
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text(m.subject));
      await tap(find.text('起草回复'));
      final button = find.byTooltip('转到系统邮箱回复');
      await tap(button);
      expect(find.textContaining('回复地址与发件人不同'), findsOneWidget);
      await tap(find.text('取消'));
      expect(saves, 0);
      await tap(button);
      await tap(find.text('打开邮箱'));
      expect(opened, isEmpty);
      await tap(button);
      await tap(find.text('打开邮箱'));
      expect(find.text('未打开系统邮箱，草稿已保存'), findsOneWidget);
      expect(p.inbox.messages[m.key]!.draft, m.suggestion);
      await tap(button);
      await tap(find.text('打开邮箱'));
      expect(opened, hasLength(2));
      expect(opened.last.path, 'to@example.invalid');
      expect(opened.last.queryParameters['body'], m.suggestion);
      expect(p.inbox.messages[m.key]!.replied, isFalse);
      expect(find.textContaining('发送状态请在邮箱中确认'), findsOneWidget);
    },
  );
  testWidgets('refresh retains filters and ignores a late load after removal', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    MailProgress box(String name, String subject) {
      final p = MailProgress(('test.invalid', name, 'test'));
      p.inbox.setEnabled(true);
      p.inbox.refresh([
        InboxMessage('1:5', 'demo', subject, 'Please confirm', null),
      ]);
      return p;
    }

    final other = (id: 1, progress: box('a@example.invalid', 'Flight A'));
    final chosen = (id: 2, progress: box('b@example.invalid', 'Flight B'));
    final latest = (
      id: 2,
      progress: box('b@example.invalid', 'Flight changed')..failed = true,
    );
    final calls = <int?>[];
    final lateRead = Completer<List<MailAccount>>();
    var reads = 0;
    await t.pumpWidget(
      MaterialApp(
        home: InboxPage(
          accounts: [other, chosen],
          load: () async {
            reads++;
            if (reads == 1) return [other, latest];
            if (reads == 2) return lateRead.future;
            return [other];
          },
          sync: (id) async {
            calls.add(id);
            return false;
          },
        ),
      ),
    );
    await t.tap(find.byTooltip('筛选账户'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(PopupMenuItem<int>, 'b@example.invalid'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Flight');
    await t.tap(find.byTooltip('刷新收件箱'));
    await t.pumpAndSettle();
    expect(calls, [2]);
    expect(find.text('Flight changed'), findsOneWidget);
    expect(find.text('Flight'), findsOneWidget);
    expect(find.textContaining('显示本机邮件'), findsOneWidget);
    expect(find.text('Flight A'), findsNothing);
    syncChanged.value++;
    syncChanged.value++;
    await t.pumpAndSettle();
    lateRead.complete([other, chosen]);
    await t.pumpAndSettle();
    expect(find.text('Flight B'), findsNothing);
    expect(find.text('Flight A'), findsNothing);
    await t.tap(find.text('该邮箱不可用，查看全部账户'));
    await t.pumpAndSettle();
    expect(find.text('Flight A'), findsOneWidget);
  });
  testWidgets('phone filters accounts and retries draft after failed save', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final a = MailProgress(('test.invalid', 'a@example.invalid', 'test'));
    final b = MailProgress(('test.invalid', 'b@example.invalid', 'test'));
    for (final p in [a, b]) {
      p.inbox.setEnabled(true);
      p.inbox.refresh([m]);
    }
    int attempt = 0;
    await t.pumpWidget(
      MaterialApp(
        home: InboxPage(
          accounts: [(id: 1, progress: a), (id: 2, progress: b)],
          save: (id, before, after) async {
            expect(id, 2);
            if (attempt++ == 0) throw StateError('offline');
          },
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('筛选账户'));
    await tap(find.widgetWithText(PopupMenuItem<int>, 'b@example.invalid'));
    expect(find.text('a@example.invalid'), findsNothing);
    await tap(find.text(m.subject));
    await tap(find.text('起草回复'));
    await tap(find.text('保存到本机'));
    expect(find.textContaining('保存失败'), findsOneWidget);
    await tap(find.text('保存到本机'));
    expect(b.inbox.messages.values.single.draft, m.suggestion);
    expect(a.inbox.messages.values.single.draft, isEmpty);
  });
}
