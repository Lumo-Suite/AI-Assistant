import 'dart:async';

import 'package:ai_assistant/health_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeReader implements HealthReader {
  Completer<void>? permission;
  @override
  Future<void> authorize(Metric metric, bool Function() active) async {
    await permission?.future;
  }

  final response = Completer<List<DailyValue>>();
  bool Function()? active;
  Metric? requested;
  @override
  Future<List<DailyValue>> read(
    Metric metric,
    DateTime now,
    bool Function() active,
  ) {
    requested = metric;
    this.active = active;
    return response.future;
  }
}

void main() {
  final now = DateTime(2026, 12, 18, 12);
  Sample sample(int from, int end, double amount, String id) => (
    id: id,
    source: 'Watch',
    from: DateTime(2026, 12, 18, from),
    to: DateTime(2026, 12, 18, end),
    value: amount,
  );
  test('sleep split at midnight, overlap counted once, future and old data ignored', () {
    final interval = sample(-2, 4, 0, 'a');
    final rows = trends(Metric.sleep, [
      interval,
      interval,
      sample(3, 6, 0, 'b'),
      sample(13, 15, 0, 'f'),
      sample(-222, -200, 0, 'o'),
    ], now);
    expect(rows.map((v) => v.amount), [360, 120]);
    expect(rows.first.sources, {'Watch'});
    expect(
      trends(Metric.workout, [
        sample(1, 2, 0, 'a'),
        sample(1, 3, 0, 'b'),
      ], now).single.amount,
      120,
    );
  });
  test('last weight and repeated steps', () {
    final a = sample(1, 1, 80, 'x'), b = sample(4, 4, 75, 'y');
    expect(trends(Metric.weight, [b, a], now).single.amount, 75);
    expect(trends(Metric.steps, [b, a, b], now).single.amount, 155);
  });
  test(
    'step aggregates win, remaining sources never combine or double count',
    () {
      final watch = sample(1, 2, 1850, 'walk');
      final phone = (
        id: 'mobile',
        from: watch.from,
        to: watch.to,
        source: 'Phone',
        value: 1970.0,
      );
      final items = [watch, watch, phone, sample(2, 3, 200, 'walk2')];
      final rows = stepTrends([], items, now);
      expect(rows.map((row) => row.amount), unorderedEquals([2050, 1970]));
      expect(
        stepTrends([sample(0, 10, 2100, 'total')], items, now).single.amount,
        2100,
      );
      expect(
        stepTrends([], [watch, sample(1, 3, 2000, 'other')], now),
        isEmpty,
      );
      expect(stepTrends([], [sample(-1, 1, 100, 'cross')], now), isEmpty);
    },
  );
  test('unstaged sessions are separate and do not fill awake gaps', () {
    final rows = sleepTrends(
      [sample(-1, 1, 0, 'night'), sample(2, 3, 0, 'night')],
      [
        sample(-1, 3, 0, 'night'),
        sample(1, 2, 0, 'duplicate'),
        sample(4, 5, 0, 'nap'),
        sample(4, 5, 0, 'nap'),
        sample(6, 7, 0, 'awake'),
      ],
      [sample(1, 2, 0, 'night'), sample(6, 7, 0, 'awake')],
      now,
    );
    expect(rows.map((r) => (r.amount, r.sessionOnly)), [
      (120.0, false),
      (60.0, true),
      (60.0, false),
    ]);
  });
  for (final cancelled in [false, true]) {
    testWidgets('permission response waits for resume, cancelled=$cancelled', (
      t,
    ) async {
      final api = FakeReader()..permission = Completer<void>();
      await t.pumpWidget(MaterialApp(home: HealthPage(reader: api)));
      await t.tap(find.text('睡眠'));
      await t.pump();
      if (cancelled) {
        await t.tap(find.byTooltip('清除本次读取'));
        await t.pump();
      }
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
      }
      api.permission!.complete();
      await t.pump();
      expect(api.requested, isNull);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
      }
      await t.pump();
      expect(api.requested, cancelled ? null : Metric.sleep);
      api.response.complete([
        (date: now, amount: 30.0, sources: {'Watch'}, sessionOnly: true),
      ]);
      await t.pumpAndSettle();
      expect(
        find.textContaining('未分期记录 30 分钟'),
        cancelled ? findsNothing : findsOneWidget,
      );
    });
  }
  testWidgets('no automatic read or stale result on background', (t) async {
    final api = FakeReader();
    await t.pumpWidget(MaterialApp(home: HealthPage(reader: api)));
    expect(api.requested, isNull);
    await t.tap(find.text('步数'));
    await t.pump();
    expect(api.requested, Metric.steps);
    expect(api.active!(), isTrue);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    expect(api.active!(), isFalse);
    api.response.complete([
      (date: now, amount: 1234.0, sources: {'Private'}, sessionOnly: false),
    ]);
    await t.pumpAndSettle();
    expect(find.text('Private'), findsNothing);
    expect(find.textContaining('1234'), findsNothing);
  });
  testWidgets('denied or empty result never implies zero', (t) async {
    final api = FakeReader();
    await t.pumpWidget(MaterialApp(home: HealthPage(reader: api)));
    await t.tap(find.text('体重'));
    api.response.complete([]);
    await t.pumpAndSettle();
    expect(find.text('暂无可读取数据'), findsOneWidget);
    expect(find.textContaining('0 kg'), findsNothing);
  });
}
