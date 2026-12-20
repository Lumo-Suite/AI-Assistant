import 'dart:convert';

import 'package:ai_assistant/gmail_access.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/microsoft_access.dart';
import 'package:ai_assistant/office_calendar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const address = 'sample@example.invalid';
  const client = '123-example.apps.googleusercontent.com';
  final now = DateTime.utc(2026, 12, 17);
  test(
    'Android interactive grant and silent access remain account scoped',
    () async {
      const channel = MethodChannel('assistant/gmail-background');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var interactive = 0;
      var revoked = false;
      messenger.setMockMethodCallHandler(officeChannel, (call) async {
        expect(call.method, 'gmailSync');
        expect(call.arguments, address);
        interactive++;
        return 'interactive-token';
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'access');
        expect(call.arguments, address);
        return revoked ? null : 'silent-token';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(officeChannel, null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      final value = await authorizeGmailSync(address);
      final p = MailProgress((gmailHost, address, value), googleOAuth: true);
      final saved = jsonEncode(p);
      expect(saved, isNot(contains('interactive-token')));
      final restored = MailProgress.decode(jsonDecode(saved));
      Future<String> read() => restored.googleToken(
        () async => fail('Android does not persist access'),
        const Duration(seconds: 1),
      );
      expect(await read(), 'silent-token');
      revoked = true;
      await expectLater(read(), throwsFormatException);
      expect(interactive, 1);
      expect(jsonEncode(restored), saved);
    },
  );
  test('old passwords stay passwords and a grant cannot be assigned to another server', () async {
    final p = MailProgress.decode(
      jsonDecode(
        jsonEncode(MailProgress((gmailHost, address, androidGmailGrant))),
      ),
    );
    expect(p.googleOAuth, isFalse);
    await expectLater(
      p.googleToken(() async {}, const Duration(seconds: 1)),
      throwsFormatException,
    );
    expect(
      () => MailProgress((
        microsoftImapHost,
        address,
        androidGmailGrant,
      ), googleOAuth: true),
      throwsFormatException,
    );
  });
  test(
    'Apple refresh preserves the application and non-rotated refresh grant',
    () async {
      final data = jsonEncode({
        'clientId': client,
        'grant': MailGrant('expired', 'first', now).encode(),
      });
      for (final rotated in ['', 'second']) {
        final next = await gmailToken(
          address,
          data,
          now: now,
          renew: (id, refresh) async {
            expect(id, client);
            expect(refresh, 'first');
            return MailGrant('new', rotated, now.add(const Duration(hours: 1)));
          },
        );
        final stored = jsonDecode(next.updated!);
        expect(stored['clientId'], client);
        expect(
          MailGrant.decode(stored['grant']).refresh,
          rotated.isEmpty ? 'first' : 'second',
        );
        final current = await gmailToken(
          address,
          next.updated!,
          now: now,
          renew: (_, _) async => fail('unexpired'),
        );
        expect(current.access, 'new');
        expect(current.updated, isNull);
      }
      await expectLater(
        gmailToken(
          address,
          data,
          now: now,
          renew: (_, _) async => MailGrant('expired', 'second', now),
        ),
        throwsFormatException,
      );
    },
  );
}
