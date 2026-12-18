import 'dart:convert';

import 'package:ai_assistant/gmail_import.dart';
import 'package:ai_assistant/gmail_page.dart';
import 'package:ai_assistant/statement.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final raw = base64Url
      .encode(
        utf8.encode(
          'Message-ID: <001@example.com>\nSubject: statement\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n\n2026-12-17 地铁 -2.00\n',
        ),
      )
      .replaceAll('=', '');
  final downloads = <String>[];
  setUp(downloads.clear);
  GmailImport fixture({int code = 200, bool mismatch = false}) => GmailImport(
    'test',
    client: MockClient((req) async {
      expect(req.method, 'GET');
      expect(req.url.origin, 'https://gmail.googleapis.com');
      expect(req.url.path, startsWith('/gmail/v1/users/me/'));
      expect(req.followRedirects, isFalse);
      expect(req.headers['Authorization'], 'Bearer test');
      if (code != 200) return http.Response('', code);
      http.Response send(Map m) =>
          http.Response.bytes(utf8.encode(jsonEncode(m)), 200);
      final key = req.url.pathSegments.last;
      if (key == 'profile') return send({'emailAddress': 'test@example.com'});
      if (key == 'messages') {
        expect(req.url.queryParameters['maxResults'], '10');
        expect(req.url.queryParameters['q'], contains('newer_than:90d'));
        return send({
          'messages': [
            for (final id in ['small', 'large', 'other']) {'id': id},
          ],
        });
      }
      if (req.url.queryParameters['format'] == 'metadata') {
        return send({
          'id': key,
          'sizeEstimate': key == 'large' ? gmailLimit + 1 : 512,
          'payload': {
            'headers': [
              {'name': 'Subject', 'value': '账单 $key'},
              {'name': 'FROM', 'value': 'bank@example.com'},
            ],
          },
        });
      }
      expect(req.url.queryParameters['format'], 'raw');
      downloads.add(key);
      return send({'id': mismatch ? 'wrong' : key, 'raw': raw});
    }),
  );
  test('Gmail selects metadata first and only fetches approved bounded raw messages', () async {
    final api = fixture();
    expect(await api.profile(), 'test@example.com');
    expect(await api.candidates(), hasLength(3));
    for (final name in ['unknown', 'large']) {
      await expectLater(api.read({name}), throwsFormatException);
    }
    expect(downloads, isEmpty);
    final plan = await api.read({'small'});
    expect(plan.rows.single.cents, -200);
    expect(downloads, ['small']);
    api.close();
    await expectLater(api.profile(), throwsFormatException);
  });
  test('never follows redirects and closes revoked access', () async {
    for (final code in [302, 401, 403]) {
      final api = fixture(code: code);
      await expectLater(api.profile(), throwsFormatException);
      expect(api.closed, code != 302);
      api.close();
    }
  });
  test('mismatched ids discard the import', () async {
    final api = fixture(mismatch: true);
    await api.candidates();
    await expectLater(api.read({'small'}), throwsFormatException);
    api.close();
  });
  for (final hide in [true, false]) {
    testWidgets(
      'phone confirms mailbox, selects one message and ${hide ? "clears on hide" : "returns draft"}',
      (t) async {
        t.view.physicalSize = const Size(320, 680);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final api = fixture();
        ImportPlan? result;
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.push<ImportPlan>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GmailPage(login: () async => api),
                      ),
                    );
                  },
                  child: const Text('测试'),
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String label) async {
          await t.ensureVisible(find.text(label));
          await t.pumpAndSettle();
          await t.tap(find.text(label));
          await t.pumpAndSettle();
        }

        await tap('测试');
        await tap('登录 Google');
        expect(find.text('test@example.com'), findsOneWidget);
        expect(find.text('账单 small'), findsNothing);
        await tap('确认邮箱并查询');
        await tap('账单 small');
        expect(downloads, isEmpty);
        if (hide) {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            t.binding.handleAppLifecycleStateChanged(state);
          }
          await t.pumpAndSettle();
          expect(find.text('test@example.com'), findsNothing);
          expect(find.text('账单 small'), findsNothing);
          expect(result, isNull);
        } else {
          await tap('核对账单 · 1 封');
          expect(result!.rows.single.cents, -200);
          expect(downloads, ['small']);
        }
        expect(api.closed, isTrue);
        expect(t.takeException(), isNull);
      },
    );
  }
}
