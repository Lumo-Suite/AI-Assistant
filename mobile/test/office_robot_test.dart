import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/office_robot.dart';
import 'package:ai_assistant/office_robot_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const key = 'synthetic-key-for-tests-1234';
  const body = '会议纪要\n下一步：核对数据';
  const slack = 'https://hooks.slack.com/services/T00000000/B00000000/$key';
  const signature = 'syntheticSignatureForTestsOnly1234567890123';
  const teams =
      'https://default000000000000000000000000000000.us.environment.api.powerplatform.com:443'
      '/powerautomate/automations/direct/workflows/0123456789abcdef0123456789abcdef'
      '/triggers/manual/paths/invoke?api-version=1&sp=%2Ftriggers%2Fmanual%2Frun&sv=1.0&sig=$signature';
  final now = DateTime.fromMillisecondsSinceEpoch(1800000000123);
  for (final robot in [
    OfficeRobot.feishu,
    OfficeRobot.ding,
    OfficeRobot.wecom,
  ]) {
    test(
      '${robot.name} uses exact host, text and signature and confirms only once',
      () async {
        final message = RobotMessage(
          robot,
          robot.prefix + key,
          robot == OfficeRobot.wecom ? '' : 'sample-secret',
          body,
        );
        var calls = 0;
        late http.Request sent;
        final client = MockClient((request) async {
          calls++;
          sent = request;
          return http.Response(
            robot == OfficeRobot.feishu
                ? '{"code":0,"StatusCode":0}'
                : '{"errcode":0}',
            200,
          );
        });
        expect(await message.send(client, now), RobotReceipt.accepted);
        expect(sent.followRedirects, isFalse);
        expect(sent.method, 'POST');
        expect(sent.url.toString(), startsWith(robot.prefix + key));
        expect(message.target, isNot(contains(key)));
        final payload = jsonDecode(utf8.decode(sent.bodyBytes));
        if (robot == OfficeRobot.feishu) {
          expect(payload, {
            'msg_type': 'text',
            'content': {'text': body},
            'timestamp': '1800000000',
            'sign': 'gLuAYBxPSLxj87k9PRKfT240Cd7jDJExh2CXeIXit/c=',
          });
        } else {
          expect(payload, {
            'msgtype': 'text',
            'text': {'content': body},
          });
          if (robot == OfficeRobot.ding) {
            expect(sent.url.queryParameters, {
              'access_token': key,
              'timestamp': '1800000000123',
              'sign': 'J79AQsV5BkvHPWNlDcKLXAoip3eUu1qbo9z2odIW1Pw=',
            });
          }
        }
        await expectLater(message.send(client, now), throwsStateError);
        expect(calls, 1);
      },
    );
  }
  test(
    'Slack sends long literal text once without alerts or unfurls',
    () async {
      final lead = 'A' * 2999;
      final text = '$lead👩‍💻 & <!channel> <@U01234567>\n$body';
      final message = RobotMessage(OfficeRobot.slack, slack, '', text);
      expect(message.target, 'Slack · T00000000 · B00000000');
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('ok\n', 200);
      });
      expect(await message.send(client, now), RobotReceipt.accepted);
      await expectLater(message.send(client, now), throwsStateError);
      final sent = requests.single;
      expect(sent.followRedirects, isFalse);
      expect(sent.method, 'POST');
      expect(sent.url, Uri.parse(slack));
      final payload = jsonDecode(utf8.decode(sent.bodyBytes));
      expect(payload, {
        'blocks': [
          for (final section in [
            lead,
            '👩‍💻 &amp; &lt;!channel&gt; &lt;@U01234567&gt;\n$body',
          ])
            {
              'type': 'section',
              'text': {'type': 'plain_text', 'text': section, 'emoji': false},
            },
        ],
        'unfurl_links': false,
        'unfurl_media': false,
        'mrkdwn': false,
      });
    },
  );
  test(
    'Teams queues a literal adaptive card at the original signed URL',
    () async {
      final message = RobotMessage(OfficeRobot.teams, teams, '', body);
      expect(message.target, 'Microsoft Teams · 工作流尾号 abcdef');
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('', 202);
      });
      expect(await message.send(client, now), RobotReceipt.queued);
      await expectLater(message.send(client, now), throwsStateError);
      final sent = requests.single;
      expect(sent.followRedirects, isFalse);
      expect(sent.method, 'POST');
      expect(sent.headers.containsKey('Authorization'), isFalse);
      expect(sent.url, Uri.parse(teams));
      expect(jsonDecode(utf8.decode(sent.bodyBytes)), {
        'type': 'message',
        'attachments': [
          {
            'contentType': 'application/vnd.microsoft.card.adaptive',
            'contentUrl': null,
            'content': {
              'type': 'AdaptiveCard',
              'version': '1.2',
              'body': [
                {
                  'type': 'RichTextBlock',
                  'inlines': [
                    {'type': 'TextRun', 'text': body},
                  ],
                },
              ],
            },
          },
        ],
      });
    },
  );
  test('rejects routing changes, missing signature, and ambiguous targets', () {
    for (final url in [
      teams,
      slack.replaceFirst('hooks.slack.com', 'hooks.slack.com.example'),
      '$slack?channel=other',
      '$slack/more',
    ]) {
      expect(
        () => RobotMessage(OfficeRobot.slack, url, '', body),
        throwsFormatException,
      );
    }
    for (final url in [
      slack,
      teams.replaceFirst('https:', 'http:'),
      teams.replaceFirst('com:443', 'com.example:443'),
      teams.replaceFirst('com:443', 'com:8080'),
      teams.replaceFirst('/manual/', '/other/'),
      teams.replaceFirst(signature, ''),
      teams.replaceFirst('manual%2Frun', 'manual%2Fother'),
      teams.replaceFirst('sv=1.0', 'sv=%FF'),
      '$teams&sig=$signature',
      '$teams#fragment',
    ]) {
      expect(
        () => RobotMessage(OfficeRobot.teams, url, '', body),
        throwsFormatException,
      );
    }
    expect(OfficeRobot.teams.accepts(teams.replaceFirst(':443', '')), isTrue);
    expect(
      () => RobotMessage(OfficeRobot.teams, teams, '', '"' * 15000),
      throwsFormatException,
    );
    expect(
      () => RobotMessage(OfficeRobot.slack, slack, '', '中' * 6001),
      throwsFormatException,
    );
  });
  for (final (robot, url) in [
    (OfficeRobot.slack, slack),
    (OfficeRobot.teams, teams),
  ]) {
    test(
      '${robot.label} never retries ambiguous or rejected submissions',
      () async {
        expect(
          () => RobotMessage(robot, url, key, body),
          throwsFormatException,
        );
        for (final pair in <(http.Response?, RobotReceipt)>[
          (http.Response(signature, 403), RobotReceipt.rejected),
          (http.Response('ok', 302), RobotReceipt.uncertain),
          (http.Response('{"errcode":0}', 200), RobotReceipt.uncertain),
          (http.Response('{"error":"bad"}', 202), RobotReceipt.uncertain),
          (http.Response('ok', 500), RobotReceipt.uncertain),
          (http.Response('a' * 65537, 200), RobotReceipt.uncertain),
          (null, RobotReceipt.uncertain),
        ]) {
          var calls = 0;
          final client = MockClient((_) async {
            calls++;
            return pair.$1 ?? (throw TimeoutException(url));
          });
          final message = RobotMessage(robot, url, '', body);
          expect(await message.send(client, now), pair.$2);
          await expectLater(message.send(client, now), throwsStateError);
          expect(calls, 1);
        }
      },
    );
  }
  test('refuses other hosts, routing fields, hidden characters and oversized content', () {
    const robot = OfficeRobot.wecom;
    final url = robot.prefix + key;
    for (final bad in [
      url.replaceFirst('https:', 'http:'),
      url.replaceFirst('.com/', '.com.example/'),
      '$url&key=$key',
      '$url#x',
      OfficeRobot.feishu.prefix + key,
    ]) {
      expect(() => RobotMessage(robot, bad, '', body), throwsFormatException);
    }
    for (final content in [
      '',
      '中' * 683,
      '<at user_id="all">all</at>',
      'hello\u202eworld',
    ]) {
      expect(
        () => RobotMessage(robot, url, '', content),
        throwsFormatException,
      );
    }
  });
  test('no automatic retry, ambiguous ack is not success and no provider message is reflected', () async {
    for (final pair in <(http.Response?, RobotReceipt)>[
      (http.Response('{"code":1,"msg":"$key"}', 200), RobotReceipt.rejected),
      (http.Response('{"code":0,"StatusCode":3}', 200), RobotReceipt.uncertain),
      (http.Response('{"errcode":0}', 200), RobotReceipt.uncertain),
      (http.Response('{"code":0}', 302), RobotReceipt.uncertain),
      (http.Response('bad', 200), RobotReceipt.uncertain),
      (null, RobotReceipt.uncertain),
    ]) {
      var calls = 0;
      final message = RobotMessage(
        OfficeRobot.feishu,
        OfficeRobot.feishu.prefix + key,
        '',
        body,
      );
      final client = MockClient((_) async {
        calls++;
        return pair.$1 ?? (throw TimeoutException(key));
      });
      final receipt = await message.send(client, now);
      expect(receipt, pair.$2);
      expect(receipt.label, isNot(contains(key)));
      expect(calls, 1);
    }
  });
  testWidgets(
    'phone switches destinations, cancels and preserves the draft on timeout',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var calls = 0;
      final controller = TextEditingController(text: body);
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextField(controller: controller),
                  TextButton(
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OfficeRobotPage(
                          text: controller.text,
                          open: () => MockClient((_) async {
                            calls++;
                            throw TimeoutException(signature);
                          }),
                        ),
                      ),
                    ),
                    child: const Text('分享'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final item = find.text(label).last;
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      await tap('分享');
      await t.enterText(find.byType(TextField).last, 'sample-secret');
      await tap('飞书');
      await tap('Slack');
      expect(find.byType(TextField), findsOneWidget);
      await t.enterText(find.byType(TextField), slack);
      await tap('核对目标和正文');
      expect(find.text(body), findsOneWidget);
      expect(find.textContaining(key), findsNothing);
      await tap('修改目标');
      await tap('Slack');
      await tap('Microsoft Teams');
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await t.pageBack();
      await t.pumpAndSettle();
      expect(calls, 0);
      expect(find.text(body), findsOneWidget);
      await tap('分享');
      await tap('飞书');
      await tap('Microsoft Teams');
      await t.enterText(find.byType(TextField), teams);
      await tap('核对目标和正文');
      expect(find.text(body), findsOneWidget);
      expect(find.textContaining(signature), findsNothing);
      expect(calls, 0);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      await tap('确认发送一次');
      expect(calls, 1);
      expect(find.text(RobotReceipt.uncertain.label), findsOneWidget);
      expect(find.textContaining(signature), findsNothing);
      expect(find.text('确认发送一次'), findsNothing);
      await tap('关闭');
      expect(find.text(body), findsOneWidget);
      expect(calls, 1);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'phone clears pending confirmation on hide and sends only on explicit approval',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var calls = 0;
      await t.pumpWidget(
        MaterialApp(
          home: OfficeRobotPage(
            text: body,
            open: () => MockClient((_) async {
              calls++;
              return http.Response('{"code":0}', 200);
            }),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await t.ensureVisible(find.text(label));
        await t.pumpAndSettle();
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }

      Future<void> preview() async {
        await t.enterText(
          find.byType(TextField).first,
          OfficeRobot.feishu.prefix + key,
        );
        await tap('核对目标和正文');
        expect(find.text(body), findsOneWidget);
        expect(find.textContaining('尾号 1234'), findsOneWidget);
        expect(calls, 0);
      }

      await preview();
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
      }
      await t.pumpAndSettle();
      expect(find.text('确认发送一次'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
      await preview();
      await tap('确认发送一次');
      expect(find.text(RobotReceipt.accepted.label), findsOneWidget);
      expect(calls, 1);
      expect(t.takeException(), isNull);
    },
  );
}
