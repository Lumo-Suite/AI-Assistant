import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/web_import.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'Notion discards a late response without clearing a newer request',
    (t) async {
      const id = '0123456789abcdef0123456789abcdef';
      final responses = [
        StreamController<List<int>>(),
        StreamController<List<int>>(),
      ];
      List<int> page(String title) => utf8.encode(
        jsonEncode({
          'object': 'page_markdown',
          'id': id,
          'markdown': '# $title',
          'truncated': false,
          'unknown_block_ids': [],
        }),
      );
      Memory? saved;
      var index = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await Navigator.push<Memory>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => WebImport(
                        notion: true,
                        open: () => MockClient.streaming((req, _) async {
                          expect(
                            req.headers['Authorization'],
                            'Bearer temporary-$index',
                          );
                          return http.StreamedResponse(
                            responses[index++].stream,
                            200,
                          );
                        }),
                      ),
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('打开'));
      await t.pumpAndSettle();
      final fields = find.byType(TextField);
      Future<void> start(int n) async {
        await t.enterText(fields.first, 'https://www.notion.so/$id');
        await t.enterText(fields.last, 'temporary-$n');
        await t.tap(find.text('读取并预览'));
        await t.pump();
        expect(index, n + 1);
      }

      await start(0);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pumpAndSettle();
      expect(
        t
            .widgetList<TextField>(fields)
            .every((f) => f.controller!.text.isEmpty),
        isTrue,
      );
      expect(find.text('读取已取消'), findsOneWidget);
      await start(1);
      responses.first.add(page('旧页面'));
      await responses.first.close();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(saved, isNull);
      expect(t.widget<TextField>(fields.last).controller!.text, 'temporary-1');
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      responses.last.add(page('新页面'));
      await responses.last.close();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pumpAndSettle();
      expect(saved?.title, '新页面');
      expect(find.byType(WebImport), findsNothing);
      expect(saved!.allowed, isFalse);
    },
  );
}
