import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/cloud_calendar.dart';
import 'package:ai_assistant/office_calendar.dart';
import 'package:ai_assistant/office_calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final date = DateTime(2026, 12, 18);
  final source = CalendarSource('a', '工作', '单位');
  http.Response ok(Map data) =>
      http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
  CloudCalendar session(
    CalendarProvider p,
    http.Response Function(Uri) handle,
  ) {
    final c = CloudCalendar(
      p,
      'local-test',
      client: MockClient((r) async {
        expect(r.headers['authorization'], 'Bearer local-test');
        expect(r.followRedirects, isFalse);
        expect(r.url.scheme, 'https');
        expect(r.method, 'GET');
        if (p == CalendarProvider.microsoft) {
          expect(r.headers['Prefer'], 'outlook.timezone="UTC"');
        }
        return handle(r.url);
      }),
    );
    addTearDown(c.close);
    return c;
  }

  test(
    'Google queries the local day, expands recurrence and reads all pages',
    () async {
      final cloud = session(CalendarProvider.google, (url) {
        expect(url.host, 'www.googleapis.com');
        if (url.path.endsWith('calendarList')) {
          return ok({
            'items': [
              {'id': 'dev/a@domain.test', 'summaryOverride': '研发'},
            ],
          });
        }
        expect(url.pathSegments, [
          'calendar',
          'v3',
          'calendars',
          'dev/a@domain.test',
          'events',
        ]);
        final q = url.queryParameters;
        expect(q['singleEvents'], 'true');
        expect(q['timeMin'], date.toUtc().toIso8601String());
        expect(q['timeMax'], DateTime(2026, 12, 19).toUtc().toIso8601String());
        if (q['pageToken'] == null) {
          return ok({
            'nextPageToken': 'a+b/c',
            'items': [
              {'status': 'cancelled'},
              {
                'attendees': [
                  {'self': true, 'responseStatus': 'declined'},
                ],
              },
              {
                'start': {'dateTime': '2026-12-18T12:15:00+05:30'},
                'end': {'dateTime': '2026-12-18T13:15:00+05:30'},
                'summary': '周会',
              },
            ],
          });
        }
        expect(q['pageToken'], 'a+b/c');
        return ok({
          'items': [
            {
              'start': {'date': '2026-12-18'},
              'end': {'date': '2026-12-19'},
              'transparency': 'transparent',
            },
            {
              'start': {'date': '2026-12-19'},
              'end': {'date': '2026-12-20'},
            },
          ],
        });
      });
      final calendars = await cloud.calendars();
      expect(calendars.single.name, '研发');
      final events = await cloud.events(calendars, date);
      expect(events.length, 2);
      final all = events.singleWhere((e) => e.all);
      expect(all.busy, isFalse);
      expect(all.start, date);
      expect(
        events.singleWhere((e) => !e.all).start.toUtc(),
        DateTime.utc(2026, 12, 18, 6, 45),
      );
    },
  );
  test(
    'Graph reads calendarView through same-path nextLink using UTC',
    () async {
      final cloud = session(CalendarProvider.microsoft, (url) {
        expect(url.host, 'graph.microsoft.com');
        if (url.path.endsWith('calendars')) {
          return ok({
            'value': [
              {
                'id': 'a',
                'name': '会议',
                'owner': {'address': 'test@example.org'},
              },
            ],
          });
        }
        expect(url.path, '/v1.0/me/calendars/a/calendarView');
        if (!url.queryParameters.containsKey('skip')) {
          expect(
            url.queryParameters['startDateTime'],
            date.toUtc().toIso8601String(),
          );
          return ok({
            '@odata.nextLink': url
                .replace(queryParameters: {'skip': '2'})
                .toString(),
            'value': [
              {'isCancelled': true},
              {
                'responseStatus': {'response': 'declined'},
              },
            ],
          });
        }
        return ok({
          'value': [
            {
              'subject': '计划',
              'location': {'displayName': '总部'},
              'showAs': 'free',
              'start': {
                'dateTime': '2026-12-18T08:30:00.0000000',
                'timeZone': 'UTC',
              },
              'end': {
                'dateTime': '2026-12-18T09:00:00.0000000',
                'timeZone': 'UTC',
              },
            },
          ],
        });
      });
      final calendars = await cloud.calendars();
      expect(calendars.single.account, 'test@example.org');
      final e = (await cloud.events(calendars, date)).single;
      expect(e.location, '总部');
      expect(e.start.toUtc(), DateTime.utc(2026, 12, 18, 8, 30));
      expect(e.busy, isFalse);
    },
  );
  test('redirects, unsafe pagination, repeated pages and malformed results fail closed', () async {
    for (final response in [
      http.Response('', 302, headers: {'location': 'https://example.org'}),
      for (final next in [
        'https://example.org/v1.0/me/calendars?a=b',
        'https://graph.microsoft.com/mail?a=b',
        'http://graph.microsoft.com/v1.0/me/calendars?a=b',
      ])
        ok({'value': [], '@odata.nextLink': next}),
      ok({}),
      ok({
        'value': [{}],
      }),
    ]) {
      var requests = 0;
      final cloud = session(CalendarProvider.microsoft, (_) {
        requests++;
        return response;
      });
      await expectLater(cloud.calendars(), throwsFormatException);
      expect(requests, 1);
    }
    final google = session(
      CalendarProvider.google,
      (_) => ok({'items': [], 'nextPageToken': 'repeat'}),
    );
    await expectLater(google.events([source], date), throwsFormatException);
  });
  test('invalid calendar dates and offsets cannot silently yield an empty schedule', () async {
    for (final provider in CalendarProvider.values) {
      for (final time in [
        '2026-02-30T09:00:00Z',
        '2026-12-18T24:00:00Z',
        '2026-12-18T09:60:00Z',
        '2026-12-18T09:00:61Z',
        '2026-12-18T09:00:00+09:70',
      ]) {
        final cloud = session(
          provider,
          (_) => ok({
            (provider == CalendarProvider.google ? 'items' : 'value'): [
              {
                'start': {'dateTime': time},
                'end': {'dateTime': '2026-12-20T10:00:00.0000000Z'},
              },
            ],
          }),
        );
        await expectLater(cloud.events([source], date), throwsFormatException);
      }
    }
  });
  test('incomplete event times never produce free time and expiration closes the session', () async {
    var count = 0;
    final cloud = session(
      CalendarProvider.google,
      (_) => count++ == 0
          ? ok({
              'items': [
                {
                  'start': {'dateTime': '2026-12-18T10:00:00'},
                  'end': {'dateTime': '2026-12-18T11:00:00'},
                },
              ],
            })
          : http.Response('', 401),
    );
    await expectLater(cloud.events([source], date), throwsFormatException);
    await expectLater(cloud.calendars(), throwsFormatException);
    expect(cloud.closed, isTrue);
    await expectLater(cloud.calendars(), throwsFormatException);
    expect(count, 2);
  });
  testWidgets(
    'changed calendar ownership and expired access invalidate availability',
    (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        officeChannel,
        (_) async => false,
      );
      var owner = 'first@example.org';
      var expired = false;
      var reads = 0;
      final cloud = session(CalendarProvider.microsoft, (uri) {
        if (uri.path.endsWith('calendars')) {
          return ok({
            'value': [
              {
                'id': 'a',
                'name': '工作',
                'owner': {'address': owner},
              },
            ],
          });
        }
        reads++;
        if (expired) return http.Response('', 401);
        return ok({
          'value': [
            {
              'subject': '设计评审',
              'start': {
                'dateTime': date
                    .add(const Duration(hours: 10))
                    .toUtc()
                    .toIso8601String(),
              },
              'end': {
                'dateTime': date
                    .add(const Duration(hours: 11))
                    .toUtc()
                    .toIso8601String(),
              },
            },
          ],
        });
      });
      await t.pumpWidget(
        MaterialApp(
          home: OfficeCalendarPage(initial: date, connect: (_) async => cloud),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String text) async {
        await t.tap(find.text(text).last);
        await t.pumpAndSettle();
      }

      Future<void> refresh() async {
        await t.tap(find.byTooltip('刷新日历'));
        await t.pumpAndSettle();
        expect(find.text('设计评审'), findsNothing);
        expect(find.textContaining('可用时段'), findsNothing);
        expect(find.text('工作'), findsNothing);
      }

      await tap('系统日历');
      await tap('Microsoft 365');
      await tap('连接 Microsoft 365');
      await tap('工作');
      await tap('查看当日安排');
      expect(find.text('设计评审'), findsOneWidget);
      expect(find.textContaining('09:00 至 10:00'), findsOneWidget);
      owner = 'second@example.org';
      await refresh();
      expect(reads, 1);
      expect(find.text('日历已变化，请重新选择'), findsOneWidget);
      await tap('重试读取日历');
      expect(find.text(owner), findsOneWidget);
      await tap('工作');
      await tap('查看当日安排');
      expect(find.text('设计评审'), findsOneWidget);
      expired = true;
      await refresh();
      expect(cloud.closed, isTrue);
      expect(find.text('连接 Microsoft 365'), findsOneWidget);
      expect(find.text(owner), findsNothing);
    },
  );
  testWidgets(
    'phone: login survives background, disconnect and provider switch clear data',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(officeChannel, (
        call,
      ) async {
        expect(call.method, 'access');
        return false;
      });
      final grant = Completer<CloudCalendar>();
      final cloud = session(
        CalendarProvider.google,
        (url) => ok({
          'items': url.path.endsWith('calendarList')
              ? [
                  {'id': 'a', 'summary': '远程日历'},
                ]
              : [
                  {
                    'summary': '季度回顾',
                    'start': {'date': '2026-12-18'},
                    'end': {'date': '2026-12-19'},
                  },
                ],
        }),
      );
      await t.pumpWidget(
        MaterialApp(
          home: OfficeCalendarPage(initial: date, connect: (p) => grant.future),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String text) async {
        final f = find.text(text).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('系统日历');
      await tap('Google Calendar');
      await t.tap(find.text('连接 Google Calendar'));
      await t.pump();
      void backgroundAndReturn() {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(state);
        }
      }

      backgroundAndReturn();
      grant.complete(cloud);
      await t.pumpAndSettle();
      await tap('远程日历');
      await tap('查看当日安排');
      expect(find.text('季度回顾'), findsOneWidget);
      backgroundAndReturn();
      await t.pumpAndSettle();
      expect(cloud.closed, isTrue);
      expect(find.text('季度回顾'), findsNothing);
      expect(find.text('连接 Google Calendar'), findsOneWidget);
      await tap('Google Calendar');
      await tap('Microsoft 365');
      expect(cloud.closed, isTrue);
      expect(find.text('远程日历'), findsNothing);
      expect(find.text('季度回顾'), findsNothing);
      expect(find.text('连接 Microsoft 365'), findsOneWidget);
      await tap('Microsoft 365');
      await tap('系统日历');
      expect(find.text('授权读取系统日历'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
