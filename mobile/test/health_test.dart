import 'dart:async';

import 'package:ai_assistant/health_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeReader implements HealthReader {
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
      (date: now, amount: 1234.0, sources: {'Private'}),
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
