import 'dart:convert';

import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/itinerary.dart';

import 'knowledge_test.dart' show TestStore;

import 'package:ai_assistant/money_plan.dart';
import 'package:ai_assistant/trip_budget.dart';
import 'package:ai_assistant/money_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2027, 1, 2);
  testWidgets(
    'Tokyo stay links from spending to live cancellation and survives source removal',
    (t) async {
      final goal = MoneyPlan(
        name: '东京五日',
        type: PlanType.trip,
        date: date,
        currency: Currency.cny,
        amount: 1500000,
      );
      final stay = Leg(LegKind.hotel, LegState.booked, {
        '订单号': 'TOK123',
        '名称': '银座酒店',
        '出发地': '东京',
        '开始': '2027-01-02 15:00',
        '结束': '2027-01-06 11:00',
        '开始时区': 'Asia/Tokyo',
        '结束时区': 'Asia/Tokyo',
        '来源': '订单邮件',
      });
      final first = Reservation.revise(stay);
      final store = TestStore()..rows = [first];
      List<MoneyPlan> values = [goal];
      await t.pumpWidget(
        MaterialApp(
          home: MoneyPage(
            orders: store,
            data: values,
            month: date,
            save: (next) async {
              values = next;
              return true;
            },
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('添加流水'));
      await t.enterText(find.byType(TextFormField).at(0), '住宿');
      await t.enterText(find.byType(TextFormField).at(1), '80000');
      await tap(find.byType(DropdownButtonFormField<Currency>));
      await tap(find.text('JPY · 日元').last);
      await t.enterText(find.byType(TextFormField).at(2), '0.045');
      await t.enterText(find.byType(TextFormField).at(3), '测试牌价');
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.text('东京五日').last);
      await tap(find.text('选择行程订单'));
      await tap(find.text('银座酒店 · 已确认'));
      expect(find.text('订单 · TOK123'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, 'T001');
      await tap(find.byType(DropdownButtonFormField<TripClaim>));
      await tap(find.text('已回款').last);
      await tap(find.text('保存'));
      final saved = Book.decode(jsonEncode(Book([], {}).copy(plans: values)))
          .plans
          .first;
      expect(saved.trip!.legId, first.id);
      expect(saved.trip!.claim, TripClaim.paid);
      expect(saved.cny, -360000);
      store.rows = [
        Reservation.revise(
          Leg(stay.kind, LegState.cancelled, stay.fields),
          prior: Reservation.decode(first),
        ),
      ];
      await tap(find.text('储蓄目标'));
      await tap(find.text('预算与报销'));
      expect(find.textContaining('银座酒店 · 已取消'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      store.rows.clear();
      await tap(find.text('预算与报销'));
      expect(find.textContaining('原行程不可用'), findsOneWidget);
      expect(find.textContaining('已回款 · ¥3600.00'), findsOneWidget);
    },
  );
  final target = MoneyPlan(
    name: '东京五日',
    type: PlanType.trip,
    date: date,
    currency: Currency.cny,
    amount: 1500000,
  );
  MoneyPlan hotel({int? rate = 45000, String key = 'A001'}) => MoneyPlan(
    name: '=hotel',
    type: PlanType.expense,
    date: date,
    currency: Currency.jpy,
    amount: 80000,
    rate: rate,
    source: rate == null ? '' : '测试牌价',
    trip: TripLink(
      target.id,
      order: 'T123',
      receipt: key,
      claim: TripClaim.paid,
    ),
  );
  final flight = MoneyPlan(
    name: '往返交通',
    type: PlanType.expense,
    date: date,
    currency: Currency.cny,
    amount: 360000,
    trip: TripLink(target.id),
  );
  test('two people, five days, 15000 CNY, foreign money, reimbursement and archive', () {
    expect(const TripEstimate(180000, 70000, 30000).cost(2, 5), 940000);
    expect(const TripEstimate(250000, 120000, 45000).cost(2, 5), 1430000);
    final book = Book.decode(
      jsonEncode(Book([], {}).copy(plans: [target, hotel(), flight])),
    );
    final b = TripBudget(target, book.plans);
    expect(b.remaining, 780000);
    expect(b.claimed(TripClaim.paid), 360000);
    expect(b.totals.original[Currency.jpy], -80000);
    expect(b.csv(), contains("'=hotel"));
    expect(b.csv(), contains('T123'));
    expect(b.csv(), contains('已回款'));
    expect(TripBudget(target, [hotel(rate: null)]).remaining, isNull);
    expect(
      TripBudget(target, [hotel(rate: null)]).claimed(TripClaim.paid),
      isNull,
    );
  });
  test('no orphan expenses, duplicate receipt, or silent restore', () {
    final bill = Bill(
      date,
      '旅行',
      -30000,
      '',
      voucher: Voucher('a001', date, '酒店'),
    );
    final book = Book([bill], {});
    expect(() => validateTrips([hotel()], []), throwsFormatException);
    expect(
      () => validateTrips([target, hotel(), hotel(key: 'a001')], []),
      throwsFormatException,
    );
    expect(
      () => Book.decode(jsonEncode(book.copy(plans: [target, hotel()]))),
      throwsFormatException,
    );
    final travel = Book([], {}).copy(plans: [target, hotel()]);
    for (final merge in [
      BackupMerge(book, travel),
      BackupMerge(travel, book),
    ]) {
      expect(merge.conflicts, isNotEmpty);
      expect(Book.decode(jsonEncode(merge.result)).plans, isNotEmpty);
    }
    final incompatible = MoneyPlan(
      id: target.id,
      name: '东京',
      type: PlanType.trip,
      date: date,
      currency: Currency.cny,
      amount: 600000,
    );
    final result = BackupMerge(
      Book([], {}).copy(plans: [incompatible]),
      travel,
    );
    expect(result.result.plans, hasLength(1));
  });
  testWidgets('small phone opens budget and adjusts estimates', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: MoneyPage(
          data: [target, hotel(), flight],
          month: date,
          save: (_) async => true,
        ),
      ),
    );
    await t.tap(find.text('储蓄目标'));
    await t.pumpAndSettle();
    await t.tap(find.text('预算与报销'));
    await t.pumpAndSettle();
    expect(find.text('预算余额 · ¥7800.00'), findsOneWidget);
    await t.tap(find.text('方案比较 · 单价估算'));
    await t.pumpAndSettle();
    expect(find.text('方案 A · ¥9400.00'), findsOneWidget);
    await t.tap(find.byTooltip('增加天数'));
    await t.pumpAndSettle();
    expect(find.text('方案 A · ¥10700.00'), findsOneWidget);
  });
}
