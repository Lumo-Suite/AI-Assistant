import 'package:ai_assistant/ledger.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_scan.dart';
import 'package:ai_assistant/microsoft_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'custom IMAP only accepts DNS hosts and keeps Microsoft on OAuth',
    () async {
      expect(imapHost(' IMAP.Team.EXAMPLE '), 'imap.team.example');
      for (final host in [...mailServers.values, 'mail-1.example.com']) {
        expect(imapHost(host), host);
      }
      expect(mailServers['126'], 'imap.126.com');
      expect(mailServers['腾讯企业邮箱'], 'imap.exmail.qq.com');
      expect(mailServers['阿里邮箱'], 'imap.aliyun.com');
      for (final host in [
        '',
        'localhost',
        'a..test',
        '-test.com',
        'host-.org',
        '127.0.0.1',
        'a.net:993',
        'imap://a.org',
        'mail.org/path',
        'me@mail.org',
        '${"a" * 64}.net',
        microsoftImapHost,
      ]) {
        expect(imapHost(host), isNull, reason: host);
      }
      for (final address in ['hello', 'qa@@example.org', 'a @b', 'a@b\ncc']) {
        expect(validMailbox(address), isFalse);
      }
      await expectLater(
        scanMailbox('mail.org:143', 'qa@team.test', 'fixture'),
        throwsFormatException,
      );
      await expectLater(
        fetchIncremental(
          MailProgress(('mail.org:143', 'qa@team.test', 'fixture')),
          () async {},
        ),
        throwsFormatException,
      );
    },
  );
  for (final background in [false, true]) {
    testWidgets(
      'phone confirms custom destination before ${background ? "sync" : "one-time import"}',
      (t) async {
        t.view.physicalSize = const Size(320, 568);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        MailLogin? result;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => result = await mailboxDialog(
                    context,
                    background: background,
                  ),
                  child: const Text('添加'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        Finder field(String label) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );
        final password = field('应用专用密码或授权码');
        final host = field('IMAP 主机名');
        final submit = find.text(background ? '授权并开启' : '只读检查');
        await tap(find.text('添加'));
        await t.enterText(field('邮箱地址'), 'qa@team.test');
        await t.enterText(password, 'old');
        await tap(find.byType(DropdownButtonFormField<String>));
        await tap(find.text('自定义 IMAP').last);
        expect(find.text('old'), findsNothing);
        await t.enterText(host, 'imap.team.test:993');
        await t.enterText(password, 'other');
        await tap(submit);
        expect(result, isNull);
        expect(find.text('确认连接'), findsNothing);
        await t.enterText(host, ' IMAP.Team.test ');
        await t.pumpAndSettle();
        expect(find.text('other'), findsNothing);
        await tap(submit);
        expect(find.text('确认连接'), findsNothing);
        await t.enterText(password, 'fixture');
        await t.pumpAndSettle();
        await tap(submit);
        expect(find.textContaining('imap.team.test（TLS 993）'), findsOneWidget);
        expect(find.textContaining('qa@team.test 的授权码'), findsOneWidget);
        await tap(find.text('返回修改'));
        expect(result, isNull);
        await tap(submit);
        await tap(find.text('确认连接'));
        expect(result, ('imap.team.test', 'qa@team.test', 'fixture'));
      },
    );
  }
}
