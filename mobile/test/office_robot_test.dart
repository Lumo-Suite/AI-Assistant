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
  final now = DateTime.fromMillisecondsSinceEpoch(1800000000123);
  for (final robot in OfficeRobot.values) {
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
