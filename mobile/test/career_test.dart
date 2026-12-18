import 'dart:convert';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:ai_assistant/career.dart';
import 'package:ai_assistant/job_post.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/life_history.dart';
import 'package:ai_assistant/memory_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('public job reads only the board and id, strips tracking and checks the result', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      expect(
        req.url.toString(),
        'https://boards-api.greenhouse.io/v1/boards/example/jobs/123',
      );
      expect(req.method, 'GET');
      expect(req.body, isEmpty);
      expect(req.followRedirects, isFalse);
      return http.Response(
        jsonEncode({
          'id': calls == 1 ? 123 : 456,
          'title': 'Engineer',
          'content': '&lt;p&gt;Go&lt;/p&gt;&lt;p&gt;Docker&lt;/p&gt;',
        }),
        200,
      );
    });
    const link = 'https://job-boards.greenhouse.io/example/jobs/123';
    final result = await fetchJob(client, '$link?ref=private');
    expect(result.description, 'Go\nDocker');
    expect(result.link, link);
    await expectLater(fetchJob(client, link), throwsFormatException);
    await expectLater(
      fetchJob(client, 'https://example.org/jobs/123'),
      throwsFormatException,
    );
    expect(calls, 2);
  });
  const resume = 'JavaScript, C++, .NET\n负责 Flutter 项目管理与交付';
  final date = DateTime(2026, 12, 18);
  test('customer timeline keeps the current stage, source and next action after reload', () {
    final lead = Memory(
      subject: Subject.customer,
      title: '测试客户',
      date: date,
      body: '续约机会',
      source: '展会',
      activities: [
        Activity(ActivityKind.proposal, date, '合同方案', cents: 10000),
        Activity(ActivityKind.conversation, date, '邮件回执'),
        Activity(ActivityKind.conversation, day(date, -1), '电话'),
        Activity(ActivityKind.opportunity, day(date, -3), '初次联系'),
        Activity(ActivityKind.won, day(date, 2), '签约'),
      ],
      deadlines: [
        Deadline('准备材料', date).finish(date),
        Deadline('核对回款', day(date, 5)),
        Deadline('跟进合同', day(date, 1)),
      ],
    );
    final stored = Memory.decode(jsonDecode(jsonEncode(lead)));
    final summary = customerSummary(stored.activities, stored.deadlines, date);
    expect(stored.source, '展会');
    expect(summary.first, contains('方案'));
    expect(summary[1], contains('邮件回执'));
    expect(summary.last, contains('跟进合同'));
    final after = customerSummary(
      stored.activities,
      stored.deadlines,
      day(date, 2),
    );
    expect(after.first, contains('成交'));
    expect(after.last, startsWith('逾期'));
  });
  test('literal skills, case deduplication and line references', () {
    final rows = matchResume(resume, 'Java、Flutter,flutter\nC、C++、.NET; 项目管理');
    expect(rows.map((r) => r.line), [null, 2, null, 1, 1, 2]);
    expect(rows[1].excerpt, contains('交付'));
    expect(() => matchResume('', 'a'), throwsFormatException);
    expect(() => matchResume(resume, ' , '), throwsFormatException);
  });
  test('source and follow-up survive save without overriding privacy', () {
    final match = jobReview(
      title: '客户端',
      source: '测试招聘页',
      evidence: matchResume(resume, 'Go、Flutter'),
      date: date,
      follow: day(date, 2),
    );
    final job = Memory(
      title: '简历',
      subject: Subject.career,
      date: date,
      body: resume,
      allowed: false,
      activities: [
        match.history,
        Activity(ActivityKind.application, date, '模拟投递'),
        Activity(ActivityKind.interview, day(date, 1), '技术面试'),
      ],
      deadlines: [match.follow!],
    );
    final saved = Memory.decode(jsonDecode(jsonEncode(job)));
    expect(saved.activities.first.detail, contains('测试招聘页'));
    expect(saved.activities.last.kind, ActivityKind.interview);
    expect(dueRecords([saved], day(date, 2)), isEmpty);
    final active = saved.change(allowed: true);
    expect(dueRecords([active], day(date, 1)), isEmpty);
    expect(dueRecords([active], day(date, 2)).single.item.action, '跟进 · 客户端');
  });
  testWidgets(
    'phone reviews terms and saves history only on final confirmation',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Memory? saved;
      final seed = Memory(
        title: '简历',
        subject: Subject.career,
        date: date,
        body: resume,
        allowed: false,
      );
      await t.pumpWidget(
        MaterialApp(
          home: MemoryEditor(
            record: seed,
            save: (before, after) async {
              saved = after;
            },
          ),
        ),
      );
      Future<void> tap(String text) async {
        final f = find.text(text);
        if (f.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            f,
            180,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('职位匹配');
      await t.enterText(find.byKey(const ValueKey('job')), '测试岗位');
      await t.enterText(find.byKey(const ValueKey('jobSource')), '招聘页');
      await t.enterText(
        find.byKey(const ValueKey('requirements')),
        'Flutter,Go',
      );
      await tap('比对简历');
      expect(find.text('简历提及 1 项 · 未找到 1 项'), findsOneWidget);
      await tap('加入求职历史');
      expect(saved, isNull);
      await tap('保存记忆');
      expect(saved!.body, resume);
      expect(saved!.allowed, isFalse);
      expect(saved!.activities.single.detail, contains('未找到 · Go'));
    },
  );
}
