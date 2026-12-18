import 'dart:convert';

import 'package:ai_assistant/source_watch.dart';
import 'package:ai_assistant/source_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final now = DateTime.now();
  SourceWatch watch(String host, {String group = '相机 A'}) => SourceWatch.create(
    Topic.product,
    group,
    'https://$host.test/product',
    '',
  );
  MockClient client(
    String amount, {
    String sku = 'abc',
    String stock = 'InStock',
    String currency = 'USD',
    bool multiple = false,
  }) {
    final offer = {
      '@type': 'Offer',
      'availability': 'https://schema.org/$stock',
      'priceCurrency': currency,
      'price': amount,
      'itemCondition': 'https://schema.org/NewCondition',
    };
    final product = {
      '@type': 'Product',
      'name': '相机',
      'sku': sku,
      'offers': multiple ? [offer, offer] : offer,
    };
    final body =
        '<script type="application/ld+json">${jsonEncode({
          '@graph': [product],
        })}</script>';
    return MockClient(
      (r) async => http.Response.bytes(
        utf8.encode(body),
        200,
        headers: {'content-type': 'text/html'},
      ),
    );
  }

  test('price precision, stock changes and mismatches never replace a verified offer', () async {
    final initial = watch('a');
    await initial.check(client('17.5000', stock: 'OutOfStock'), now);
    expect(initial.product!.label, 'USD 17.50 · 缺货');
    final w = SourceWatch.from(initial.save());
    await w.check(client('16.75'), now);
    expect(w.unread, 1);
    expect(w.history.first.item.summary, contains('降价 USD 0.75'));
    expect(w.history.first.item.summary, contains('恢复供应'));
    await w.check(client('16.750'), now);
    expect(w.history.length, 2);
    for (final invalid in [
      client('16', sku: 'other'),
      client('15', currency: 'EUR'),
      client('13', multiple: true),
      client('0'),
      client('13.4567'),
    ]) {
      await w.check(invalid, now);
      expect(w.failure, isNotNull);
      expect(w.history.length, 2);
      expect(w.product!.amount, 16750);
    }
    await w.check(client('18'), now);
    expect(w.failure, isNull);
    expect(w.unread, 1);
  });

  test('comparison filters unavailable, mismatched and stale stock then sorts by price', () async {
    final a = watch('a'),
        b = watch('b'),
        c = watch('c'),
        d = watch('d'),
        e = watch('e'),
        f = watch('f', group: '其他');
    await a.check(client('20'), now);
    await b.check(client('12'), now);
    await c.check(client('11', stock: 'OutOfStock'), now);
    await d.check(client('12', currency: 'CNY'), now);
    await e.check(client('11'), now.subtract(const Duration(hours: 25)));
    await f.check(client('12'), now);
    expect(productComparisons([a, b, c, d, e, f], a, now), [b, a]);
    b.paused = true;
    expect(productComparisons([a, b], a, now), [a]);
  });

  testWidgets('phone shows two available prices and seller names', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = TestStore();
    final a = watch('a'), b = watch('b');
    await t.runAsync(() async {
      await a.check(client('20'), now);
      await b.check(client('12'), now);
    });
    store.rows.addAll([a.save(), b.save()]);
    await t.pumpWidget(MaterialApp(home: SourcePage(store: store)));
    await t.pumpAndSettle();
    await t.tap(find.text('相机 A').first);
    await t.pumpAndSettle();
    expect(find.textContaining('b.test · 相机'), findsNothing);
    await t.tap(find.text('24 小时内有货报价 · 2'));
    await t.pumpAndSettle();
    expect(find.textContaining('b.test · 相机'), findsOneWidget);
    expect(
      t.getTopLeft(find.textContaining('b.test · 相机')).dy,
      lessThan(t.getTopLeft(find.textContaining('a.test · 相机')).dy),
    );
    await t.tap(find.text('24 小时内有货报价 · 2'));
    await t.pumpAndSettle();
    expect(find.textContaining('b.test · 相机'), findsNothing);
    await t.tap(find.text('24 小时内有货报价 · 2'));
    await t.pumpAndSettle();
    expect(find.textContaining('b.test · 相机'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
