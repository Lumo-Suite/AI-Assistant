import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/statement.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'large attachment resumes after restart including card and warning',
    () async {
      var p = MailProgress(('test.invalid', 'demo', 'test'));
      final day = DateTime(2026, 12, 17);
      final rows = List.generate(502, (i) => Bill(day, '交通', -100, '地铁$i'));
      final card = Position(FinanceKind.card, '示例', 200, day);
      Future<void> check() => p.process(
        epoch: 1,
        end: 9,
        headers: [(uid: 9, size: 100, subject: '银行账单')],
        read: (_) async => ImportPlan(rows, ['检查'], [card]),
        checkpoint: () async {},
        outOfTime: () => false,
      );
      await check();
      expect(p.count, 500);
      expect(p.more, isTrue);
      expect(p.cursor, 0);
      p.acknowledge(p.plan);
      p = MailProgress.decode(jsonDecode(jsonEncode(p)));
      await check();
      expect(p.rows.keys, rows.skip(500).map((b) => b.id));
      expect(p.cards.keys, [card.id]);
      expect(p.cursor, 9);
      expect(p.offset, 0);
      expect(p.warnings, hasLength(1));
      final saved = alreadyBooked(Book([rows.last], {}, [card]), p.plan);
      p.acknowledge(saved);
      expect(p.rows.keys, [rows[500].id]);
      expect(p.cards, isEmpty);
      expect(p.warnings, hasLength(1));
    },
  );
  const login = ('imap.gmail.com', 'demo@example.com', 'test');
  final date = DateTime(2026, 12, 15);
  ImportPlan plan(int uid) =>
      ImportPlan([Bill(date, '交通', -100, '公交', id: 'b$uid')], []);
  MailHeader header(int uid) => (uid: uid, size: 100, subject: '银行账单');
  MailProgress reload(MailProgress p) =>
      MailProgress.decode(jsonDecode(jsonEncode(p)));
  test('out of order and duplicate headers, interrupted fetch resumes at failed UID', () async {
    var p = MailProgress(login);
    var saved = reload(p);
    final calls = <int>[];
    Future<void> check(bool offline) => p.process(
      epoch: 5,
      end: 9,
      headers: [
        header(9),
        header(5),
        header(5),
        (uid: 7, size: 34, subject: '普通邮件'),
      ],
      read: (uid) async {
        calls.add(uid);
        if (offline && uid == 9) throw Exception();
        return plan(uid);
      },
      checkpoint: () async {
        saved = reload(p);
      },
      outOfTime: () => false,
    );
    await expectLater(check(true), throwsException);
    p = saved;
    expect(p.cursor, 5);
    await check(false);
    await check(false);
    expect(calls, [5, 9, 9]);
    expect(p.count, 2);
    expect(p.more, isFalse);
    p.acknowledge(plan(5));
    expect(reload(p).rows.keys, ['b9']);
  });

  test(
    'body limit resumes on the next batch without losing later arrivals',
    () async {
      final p = MailProgress(login);
      final headers = List.generate(14, (i) => header(i + 1));
      Future<void> check() => p.process(
        epoch: 1,
        end: 14,
        headers: headers,
        read: (uid) async => plan(uid),
        checkpoint: () async {},
        outOfTime: () => false,
      );
      await check();
      expect(p.cursor, 10);
      expect(p.more, isTrue);
      final review = p.plan;
      await check();
      p.acknowledge(review);
      expect(p.count, 4);
      expect(p.cursor, 14);
      expect(p.more, isFalse);
    },
  );

  test('UID reset, size limits and exhausted background time', () async {
    final p = MailProgress(login)
      ..validity = 123
      ..cursor = 100;
    Future<void> check(bool expired) => p.process(
      epoch: 3,
      end: 2,
      headers: [(uid: 1, size: 9000000, subject: 'invoice'), header(2)],
      read: (uid) async => plan(uid),
      checkpoint: () async {},
      outOfTime: () => expired,
    );
    await check(true);
    expect(p.cursor, 0);
    expect(p.more, isTrue);
    await check(false);
    expect(p.warnings, hasLength(2));
    expect(p.rows.keys, ['b2']);
    expect(p.validity, 3);
  });
  test('pending queue pauses before the next message and can resume', () async {
    final p = MailProgress(login);
    for (int i = 1; i <= 500; i++) {
      p.rows['b$i'] = plan(i).rows.single;
    }
    Future<void> check() => p.process(
      epoch: 1,
      end: 501,
      headers: [header(501)],
      read: (uid) async => plan(uid),
      checkpoint: () async {},
      outOfTime: () => false,
    );
    await check();
    expect(p.more, isTrue);
    expect(p.cursor, 0);
    p.acknowledge(p.plan);
    await check();
    expect(p.rows.keys, ['b501']);
  });
}
