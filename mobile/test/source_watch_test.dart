import 'dart:async';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/brief.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/source_page.dart';
import 'package:ai_assistant/source_reader.dart';
import 'package:ai_assistant/source_watch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Store implements MemoryStore {
  Memory? row;
  @override
  Future<List<Memory>> read() async => [?row];
  @override
  Future<void> write(Memory? before, Memory? after) async {
    if (row?.revision != before?.revision) {
      throw const FormatException('changed');
    }
    row = after;
  }
}

const link = 'https://news.example.org/feed';
final now = DateTime(2026, 12, 18, 8);
http.Response feed(int n) => http.Response(
  '<rss><channel><item><title>News $n</title><link>/$n</link><guid>$n</guid><pubDate>Fri, 18 Dec 2026 10:00:00 GMT</pubDate></item></channel></rss>',
  200,
);

void main() {
  testWidgets('changed last paragraph appears in unread brief until paused', (
    t,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    var w = SourceWatch.create(Topic.policy, '政策', link, '');
    for (final value in ['A', 'B']) {
      final page = '<main><p>${"intro " * 120}</p><p>Price $value</p></main>';
      final response = await t.runAsync(() async {
        await w.check(
          MockClient(
            (r) async => http.Response(
              page,
              200,
              headers: {'content-type': 'text/html'},
            ),
          ),
          now,
        );
        return SourceWatch.from(w.save());
      });
      w = response!;
    }
    expect(w.history.first.item.summary, 'Price B');
    final sources = Store()..row = w.save();
    await t.pumpWidget(
      MaterialApp(
        home: Brief(
          agenda: Agenda(SharedPreferencesAsync()),
          sources: sources,
          save: (_) async => true,
          edit: (_) async {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('动态监测 · 1 条未读'), findsOneWidget);
    sources.row = sources.row!.change(archived: true);
    await t.tap(find.byTooltip('刷新'));
    await t.pumpAndSettle();
    expect(find.text('动态监测 · 1 条未读'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  test('public source restrictions and no redirect following', () async {
    for (final url in [
      'http://news.org',
      'https://user@news.org',
      'https://127.0.0.1/',
      'https://server.local/',
      'https://[::1]',
      'https://news.org:123',
    ]) {
      expect(() => sourceUri(url), throwsFormatException);
    }
    final client = MockClient((request) async {
      expect(request.url.toString(), link);
      return http.Response(
        '',
        302,
        headers: {'location': 'https://example.org/'},
      );
    });
    await expectLater(
      readSource(client, sourceUri(link), []),
      throwsFormatException,
    );
  });
  test(
    'Atom matching and relative links preserve provider time separately',
    () async {
      final client = MockClient(
        (r) async => http.Response(
          '<feed xmlns="http://www.w3.org/2005/Atom"><entry><id>one</id><title>Product</title><summary>update</summary><updated>2026-12-17T09:00:00Z</updated><link href="/product"/></entry><entry><title>Other</title></entry></feed>',
          200,
        ),
      );
      final w = SourceWatch.create(
        Topic.competitor,
        'news',
        link,
        'UPDATE，release',
      );
      await w.check(client, now);
      final result = SourceWatch.from(w.save());
      expect(result.history.single.found, now);
      expect(result.history.single.item.published, '2026-12-17T09:00:00Z');
      expect(
        result.history.single.item.link,
        'https://news.example.org/product',
      );
      expect(result.unread, 0);
    },
  );
  test('HTML changes ignore scripts and unrelated paragraphs and detect a return to a previous value', () async {
    final w = SourceWatch.create(Topic.market, 'news', link, 'Price');
    for (final price in [10, 10, 12, 10]) {
      await w.check(
        MockClient(
          (r) async => http.Response(
            '<main><script>Price 3</script><p>Price $price</p><p>Other ${w.unread}</p></main>',
            200,
            headers: {'content-type': 'text/html'},
          ),
        ),
        now,
      );
    }
    expect(w.unread, 2);
    expect(w.history.first.item.summary, 'Price 10');
  });
  test('hourly RSS cursor, replay, timeout and concurrent pause', () async {
    final store = Store();
    final w = SourceWatch.create(Topic.industry, 'updates', link, '');
    await store.write(null, w.save());
    var calls = 0;
    Future<bool> check(int minute, int n) => checkSources(
      store: store,
      clock: now.add(Duration(minutes: minute)),
      openClient: () => MockClient((r) async {
        calls++;
        if (n < 0) throw TimeoutException('lost connection');
        return feed(n);
      }),
    );
    await check(0, 1);
    await check(59, 2);
    expect(calls, 1);
    await check(60, 2);
    await check(120, 1);
    expect(await check(180, -1), isFalse);
    final result = SourceWatch.from(store.row!);
    expect(result.unread, 1);
    expect(result.history.length, 2);
    expect(result.failure, contains('超时'));
    expect(result.success, now.add(const Duration(hours: 2)));
    await checkSources(
      store: store,
      id: store.row!.id,
      openClient: () => MockClient((r) async {
        final before = store.row!;
        await store.write(before, before.change(archived: true));
        return feed(3);
      }),
    );
    expect(store.row!.archived, isTrue);
    await check(300, 4);
    expect(calls, 4);
    expect(SourceWatch.from(store.row!).history.length, 2);
  });
  testWidgets('phone subscription, update, read, pause and remove', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = Store();
    var n = 0, schedules = 0;
    await t.pumpWidget(
      MaterialApp(
        home: SourcePage(
          store: store,
          client: () => MockClient((r) async => feed(++n)),
          schedule: () async {
            schedules++;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('添加来源'));
    await t.enterText(find.byType(TextField).first, '日报');
    await t.enterText(find.byType(TextField).at(1), link);
    await tap(find.text('订阅并定期检查'));
    expect(
      SourceWatch.from(store.row!).failure,
      isNull,
      reason: store.row!.body,
    );
    expect(SourceWatch.from(store.row!).history.single.item.title, 'News 1');
    await tap(find.text('日报'));
    expect(
      find.text('News 1'),
      findsOneWidget,
      reason: t
          .widgetList<Text>(find.byType(Text))
          .map((e) => e.data)
          .join(' '),
    );
    await tap(find.byTooltip('立即检查'));
    expect(find.textContaining('未读 1'), findsOneWidget);
    await tap(find.byTooltip('全部已读'));
    expect(SourceWatch.from(store.row!).unread, 0);
    await tap(find.byTooltip('暂停监测'));
    expect(store.row!.archived, isTrue);
    await tap(find.byTooltip('删除来源'));
    await tap(find.text('删除'));
    expect(store.row, isNull);
    expect(schedules, 3);
    expect(t.takeException(), isNull);
  });
}
