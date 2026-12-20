import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/border_guide.dart';

import 'package:ai_assistant/itinerary.dart';
import 'package:ai_assistant/itinerary_page.dart';
import 'package:ai_assistant/travel_kit.dart';
import 'package:ai_assistant/travel_kit_page.dart';
import 'package:ai_assistant/travel_weather.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'knowledge_test.dart' show TestStore;

void main() {
  final order = Reservation.decode(
    Reservation.revise(
      Leg(LegKind.hotel, LegState.booked, {
        '订单号': 'TEST123',
        '名称': '酒店',
        '来源': '测试',
        '出发地': '东京',
        '开始': '2026-12-19 15:00',
        '结束': '2026-12-21 11:00',
        '开始时区': 'Asia/Tokyo',
        '结束时区': 'Asia/Tokyo',
      }),
    ),
  );
  const tokyo = City('东京', '日本', 'JP', '东京', 'Asia/Tokyo', 35.6, 139.7);
  test(
    'translation follows the exact official article and stays out of exports',
    () {
      final link = borderSources['GB']!.values.first;
      final now = DateTime.now();
      BorderGuide guide(String text, [String? updated]) =>
          BorderGuide(link, updated, now, [text]);
      final old = guide('Passport').translated(['护照']);
      final kit = TravelKit.decode(order);
      kit.guides[link] = old;
      final saved = Reservation.decode(kit.save(order));
      final reopened = TravelKit.decode(saved).guides[link]!;
      expect(reopened.chinese, ['护照']);
      expect(itineraryCalendar([saved]), isNot(contains('护照')));
      expect(old.refreshed(guide('Passport')).chinese, ['护照']);
      expect(old.refreshed(guide('Visa')).chinese, isNull);
      expect(old.refreshed(guide('Passport', '2026-12-20')).chinese, isNull);
      expect(
        BorderGuide.decode({
          ...old.toJson(),
          'chinese': ['bad', 'extra'],
        }).chinese,
        isNull,
      );
      expect(() => old.translated([' ']), throwsFormatException);
    },
  );
  testWidgets(
    'phone saves bilingual guide on back and reopens without a model or network',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final kit = TravelKit.decode(order)..select(tokyo);
      final link = borderSources['JP']!.values.first;
      kit.guides[link] = BorderGuide(link, null, DateTime.now(), [
        'Check your passport.',
      ]);
      final store = TestStore()..rows.add(kit.save(order));
      const channel = MethodChannel('assistant/translation');
      final calls = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'availability') return 'installed';
        expect(call.arguments['lines'], ['Check your passport.']);
        return ['请核对护照。'];
      });
      await t.pumpWidget(MaterialApp(home: ItineraryPage(store: store)));
      await t.pumpAndSettle();
      Future<void> tap(String value) async {
        final f = find.text(value);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('出行准备');
      await tap('入境与过境查验');
      await tap('整份译为中文');
      expect(find.text('请核对护照。'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap('保存并返回');
      expect(
        TravelKit.decode(Reservation.decode(store.rows.single))
            .guides[link]!
            .chinese,
        ['请核对护照。'],
      );
      await tap('出行准备');
      await tap('入境与过境查验');
      expect(find.text('请核对护照。'), findsOneWidget);
      expect(find.text('Check your passport.'), findsOneWidget);
      expect(calls, ['availability', 'translate']);
      expect(t.takeException(), isNull);
    },
  );
  Future<BorderGuide> parse(String code, String markup) => fetchBorder(
    MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(markup),
        200,
        headers: {'content-type': 'text/html'},
      ),
    ),
    borderSources[code]!.values.first,
  );
  test('Canada keeps transit conditions together, including short items and exceptions', () async {
    expect(borderRegion('CA'), 'CA');
    final link = borderSources['CA']!.values.last;
    final guide = await fetchBorder(
      MockClient((request) async {
        expect(request.url.toString(), link);
        return http.Response(
          '''
          <meta name="dcterms.modified" content="2025-06-02">
          <main>
          <p>You need a transit visa if all conditions apply:</p>
          <ul>
            <li>two international flights</li>
            <li>48 hours or less</li>
            <li>no valid visitor visa</li>
            <li><p>not eligible for an <strong>eTA</strong></p></li>
            <li hidden>hidden passport questionnaire</li>
          </ul>
          <p>Separate rules apply for an eTA.</p>
          </main>
        ''',
          200,
          headers: {'content-type': 'text/html'},
        );
      }),
      link,
    );
    expect(guide.updated, '2025-06-02');
    expect(guide.paragraphs, [
      'You need a transit visa if all conditions apply:\n'
          '• two international flights\n• 48 hours or less\n• no valid visitor visa\n• not eligible for an eTA',
      'Separate rules apply for an eTA.',
    ]);
    final kit = TravelKit.decode(order);
    kit.guides[link] = guide.translated(['条件清单', '其他要求']);
    final saved = TravelKit.decode(Reservation.decode(kit.save(order)))
        .guides[link]!;
    expect(saved.paragraphs, guide.paragraphs);
    expect(saved.chinese, ['条件清单', '其他要求']);
    expect(
      saved
          .refreshed(
            BorderGuide(link, guide.updated, guide.checked, [
              guide.paragraphs.first.replaceFirst('48', '24'),
              guide.paragraphs.last,
            ]),
          )
          .chinese,
      isNull,
    );
  });
  test('nested requirements retain their parent and oversized lists cannot leak a partial rule', () async {
    final guide = await parse('CA', '''
      <main>
      <p>You must:</p>
      <ol><li>hold a valid passport</li><li>have enough money
          <ul><li>depending on the length of stay</li></ul></li></ol>
      <p>A visa exemption only applies if:</p>
      <ul><li>You hold a passport from this country.</li><li>${'x' * 1500}</li></ul>
      <p>Check ESTA before you leave home.</p>
      </main>''');
    expect(guide.paragraphs, [
      'You must:\n• hold a valid passport\n• have enough money\n◦ depending on the length of stay',
      'Check ESTA before you leave home.',
    ]);
  });
  test('official accordion and wrapper forms preserve public guidance and exclude unrelated content', () async {
    final sg = await parse(
      'SG',
      '''
      <main>
      <button id="info" aria-controls="transit">Transit</button>
      <div id="transit" class="content-block-accordion__panel" role="region" aria-labelledby="info" hidden>
        <p>Check whether your transit requires immigration clearance.</p></div>
      <div id="other" class="content-block-accordion__panel" role="region" aria-labelledby="info" hidden>
        <p>Private transit details are hidden here.</p></div>
      <form><p>Enter your passport information here.</p></form>
      </main><footer><div class="copyright"><p class="next-line">Last updated 25 Nov 2026</p></div></footer>''',
    );
    expect(sg.updated, '2026-11-25');
    expect(sg.paragraphs.single, startsWith('Check whether'));
    final au = await parse(
      'AU',
      '<form><main><p>Check the visa conditions before departure.</p></main><span id="pageModified">25/09/2026 12:00 PM</span></form>',
    );
    expect(au.updated, '2026-09-25');
    expect(au.paragraphs.single, contains('conditions'));
    expect(
      (await parse(
        'US',
        '<main><p>Check your travel documents before departure.</p><p id="last-updated">LAST UPDATED: April 14, 2026</p></main>',
      )).updated,
      '2026-04-14',
    );
    expect(
      (await parse(
        'US',
        '<main><p>Check your travel documents before departure.</p><p id="last-updated">LAST UPDATED: April 31, 2026</p></main>',
      )).updated,
      isNull,
    );
  });
  test('Schengen article retains late transit and passport paragraphs and matches date to page', () async {
    expect(borderRegion('DE'), 'SCHENGEN');
    expect(borderRegion('CH'), 'SCHENGEN');
    expect(borderRegion('GB'), 'GB');
    expect(borderRegion('IE'), isNull);
    final page = borderSources['SCHENGEN']!.values.single.replaceFirst(
      '_en',
      '',
    );
    final guide = await parse('SCHENGEN', '''
       <script type="application/ld+json">{"@graph":[{"@type":"CreativeWork","url":"other","dateModified":"2020-10-10"},
         {"@type":"CreativeWork","url":"$page","dateModified":"2026-11-18T18:25:30+01:00"}]}</script>
       <main>${List.generate(16, (i) => '<p>General visa application instructions $i</p>').join()}
       <p>Airport transit requirements vary by country.</p>
       <p>A valid passport may be required at the border.</p></main>''');
    expect(guide.updated, '2026-11-18T18:25:30+01:00');
    expect(guide.paragraphs, hasLength(12));
    expect(guide.paragraphs.last, contains('passport'));
    expect(guide.paragraphs[10], contains('Airport transit'));
  });
  testWidgets(
    'phone reopens both offline guides and preserves them after failed refresh',
    (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final kit = TravelKit.decode(order)..select(tokyo);
      for (final code in ['JP', 'SG']) {
        final url = borderSources[code]!.values.first;
        kit.guides[url] = BorderGuide(
          url,
          null,
          DateTime.now().subtract(const Duration(days: 9)),
          ['$code 已存内容'],
        );
      }
      final record = kit.save(order);
      final store = TestStore()..rows.add(record);
      var requests = 0;
      var cancelled = false;
      await t.pumpWidget(
        MaterialApp(
          home: TravelKitPage(
            order: Reservation.decode(record),
            store: store,
            client: MockClient.streaming((_, _) async {
              requests++;
              final body = StreamController<List<int>>(
                onCancel: () async {
                  cancelled = true;
                },
              );
              return http.StreamedResponse(body.stream, 403);
            }),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('入境与过境查验'));
      expect(find.text('JP 已存内容'), findsOneWidget);
      await tap(find.widgetWithText(ChoiceChip, '新加坡'));
      expect(find.text('SG 已存内容'), findsOneWidget);
      expect(find.textContaining('已满 7 天'), findsOneWidget);
      expect(requests, 0);
      await tap(find.text('刷新官方摘录'));
      for (
        var i = 0;
        i < 20 && find.textContaining('403').evaluate().isEmpty;
        i++
      ) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(requests, 1);
      expect(cancelled, isTrue);
      expect(find.textContaining('403'), findsOneWidget);
      expect(find.text('SG 已存内容'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  test('official excerpts keep provider date separate and persist in offline order', () async {
    final link = borderSources['GB']!.values.first;
    var changed = false;
    final client = MockClient((request) async {
      expect(request.url.toString(), link);
      return http.Response(
        '<html><head>${changed ? '' : '<meta name="govuk:public-updated-at" content="2026-12-01T10:00:00Z">'}</head><body><nav><p>passport navigation should not be read</p></nav><main><p>Check your passport before travelling.</p></main></body></html>',
        200,
        headers: {'content-type': 'text/html'},
      );
    });
    final guide = await fetchBorder(client, link);
    expect(guide.updated, '2026-12-01T10:00:00Z');
    expect(guide.paragraphs.single, 'Check your passport before travelling.');
    final kit = TravelKit.decode(order);
    kit.guides[link] = guide;
    final saved = TravelKit.decode(Reservation.decode(kit.save(order)));
    expect(saved.guides[link]!.checked, guide.checked);
    changed = true;
    expect((await fetchBorder(client, link)).updated, isNull);
    await expectLater(
      fetchBorder(client, 'https://example.org/'),
      throwsFormatException,
    );
    await expectLater(
      fetchBorder(MockClient((_) async => http.Response('', 301)), link),
      throwsFormatException,
    );
  });
  test('kit stays with the order and is excluded from calendar and revision history', () {
    final kit = TravelKit.decode(order);
    expect(kit.totalDays, 3);
    kit.select(tokyo);
    kit.notes = 'private note';
    kit.checked.add(kit.packing.first);
    kit.weather = [
      WeatherDay('2026-12-18', 1, 5, 90),
      WeatherDay('2026-12-19', 16, 22, 10),
      WeatherDay('2026-12-21', 16, 31, 20),
    ];
    final updated = Reservation.decode(kit.save(order));
    final saved = TravelKit.decode(updated);
    expect(saved.days.length, 2);
    expect(saved.packing, contains('透气短袖、防晒帽和防晒用品'));
    expect(saved.packing, isNot(contains('雨伞或防水外套')));
    expect(saved.checked.single, saved.packing.first);
    expect(itineraryCalendar([updated]), isNot(contains(kit.notes)));
    final changed = Reservation.decode(
      Reservation.revise(
        Leg(LegKind.hotel, LegState.changed, {
          ...order.current.fields,
          '结束': '2026-12-22 11:00',
        }),
        prior: updated,
      ),
    );
    final review = TravelKit.decode(changed);
    expect(review.notes, kit.notes);
    expect(() => review.save(changed), throwsFormatException);
    review.revision = changed.history.length;
    expect(Reservation.decode(review.save(changed)).history.length, 2);
    review.select(
      const City('London', 'UK', 'GB', '', 'Europe/London', 51.5, 0),
    );
    expect(review.weather, isEmpty);
    expect(review.checked, isEmpty);
  });
  test('weather request discloses only destination, validates units and uses city time', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), isNot(contains('TEST123')));
      if (request.url.path.endsWith('search')) {
        expect(request.url.queryParameters['name'], 'Tokyo');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'results': [tokyo],
            }),
          ),
          200,
        );
      }
      expect(request.url.queryParameters['timezone'], 'Asia/Tokyo');
      return http.Response(
        jsonEncode({
          'daily_units': {
            'temperature_2m_max': '°F',
            'temperature_2m_min': '°F',
            'precipitation_probability_max': '%',
          },
        }),
        200,
      );
    });
    final result = await findCities(client, '东京');
    expect(result.single.country, '日本');
    await expectLater(
      getForecast(client, result.single),
      throwsFormatException,
    );
  });
  testWidgets('small screen saves and reopens packing without network', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final store = TestStore()..rows.add(order.record);
    await t.pumpWidget(MaterialApp(home: ItineraryPage(store: store)));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('出行准备'));
    await tap(find.text('核对护照有效期及空白页'));
    await tap(find.byTooltip('保存离线资料'));
    expect(
      TravelKit.decode(Reservation.decode(store.rows.single)).checked.length,
      1,
    );
    await tap(find.text('出行准备'));
    expect(
      t.widget<CheckboxListTile>(find.byType(CheckboxListTile).first).value,
      isTrue,
    );
    expect(t.takeException(), isNull);
  });
}
