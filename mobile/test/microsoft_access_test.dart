import 'dart:convert';

import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/microsoft_access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 17);
  MailProgress sample(DateTime expires) => MailProgress((
    microsoftImapHost,
    'sample@example.invalid',
    MailGrant('old', 'first', expires).encode(),
  ));
  test('unexpired Microsoft account uses existing grant only', () async {
    final p = sample(now.add(const Duration(hours: 1)));
    expect(
      await p.microsoftToken(
        () async => fail('checkpoint'),
        now: now,
        renew: (_) async => fail('renew'),
      ),
      'old',
    );
  });
  test(
    'refresh rotates only this account and survives reloading the queue',
    () async {
      final p = sample(now), other = sample(now);
      p.cursor = 76;
      late MailProgress saved;
      expect(
        await p.microsoftToken(
          () async {
            saved = MailProgress.decode(jsonDecode(jsonEncode(p)));
          },
          now: now,
          renew: (refresh) async {
            expect(refresh, 'first');
            return MailGrant(
              'new',
              'second',
              now.add(const Duration(hours: 1)),
            );
          },
        ),
        'new',
      );
      expect(saved.cursor, 76);
      expect(MailGrant.decode(saved.login.$3).refresh, 'second');
      expect(MailGrant.decode(other.login.$3).refresh, 'first');
    },
  );
  test('preserve refresh token if service does not rotate it and reject stale access', () async {
    final p = sample(now);
    await expectLater(
      p.microsoftToken(
        () async => fail('no checkpoint'),
        now: now,
        renew: (_) async => MailGrant('new', 'second', now),
      ),
      throwsFormatException,
    );
    expect(MailGrant.decode(p.login.$3).access, 'old');
    await p.microsoftToken(
      () async {},
      now: now,
      renew: (_) async =>
          MailGrant('new', '', now.add(const Duration(hours: 1))),
    );
    expect(MailGrant.decode(p.login.$3).refresh, 'first');
  });
  test('password accounts never enter OAuth refresh', () async {
    final p = MailProgress(('imap.gmail.com', 'demo@example.invalid', 'demo'));
    await expectLater(
      p.microsoftToken(
        () async => fail('must not save'),
        now: now,
        renew: (_) async => fail('not OAuth'),
      ),
      throwsFormatException,
    );
  });
}
