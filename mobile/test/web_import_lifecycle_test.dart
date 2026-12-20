import 'dart:async';
import 'dart:convert';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/memory_store.dart';
import 'package:ai_assistant/web_import.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Store implements MemoryStore {
  final rows = <Memory>[];
  @override
  Future<List<Memory>> read() async => [...rows];
  @override
  Future<void> write(Memory? before, Memory? after) async {
    rows.remove(before);
    if (after != null) rows.add(after);
  }
}

void main() {
  testWidgets(
    'Notion batch compares, skips duplicates and saves only reviewed pages',
    (t) async {
      const id = '0123456789abcdef0123456789abcdef';
      const absent = '0123456789abcdef0123456789abcdee';
      final old = Memory(
        subject: Subject.project,
        title: '本机标题',
        body: '本机修改',
        date: DateTime(2026),
        source: 'https://www.notion.so/$id',
        archived: true,
        allowed: true,
      );
      final store = _Store()..rows.add(old);
      final calls = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: WebImport(
            notion: true,
            store: store,
            open: () => MockClient((req) async {
              final page = req.url.pathSegments[2];
              calls.add(page);
              if (page == absent) return http.Response('', 403);
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'object': 'page_markdown',
                    'id': page,
                    'markdown': '# 新版本',
                    'truncated': false,
                    'unknown_block_ids': [],
                  }),
                ),
                200,
              );
            }),
          ),
        ),
      );
      final fields = find.byType(TextField);
      await t.enterText(
        fields.first,
        'https://www.notion.so/$id\nhttps://team.notion.site/Docs-${id.toUpperCase()}?pvs=1\nhttps://www.notion.so/$absent',
      );
      await t.enterText(fields.last, 'one-time');
      await t.tap(find.text('读取并预览'));
      for (var i = 0; i < 8; i++) {
        await t.runAsync(() => Future<void>.delayed(Duration.zero));
        await t.pump(const Duration(milliseconds: 400));
      }
      expect(calls, [id, absent]);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await t.pumpAndSettle();
      expect(find.textContaining('重复链接'), findsOneWidget);
      expect(find.textContaining('无法访问页面'), findsOneWidget);
      expect(t.widget<TextField>(fields.last).controller!.text, isEmpty);
      Future<void> tap(String label) async {
        final item = find.text(label);
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      await tap('本机标题');
      expect(find.text('本机修改'), findsOneWidget);
      expect(find.text('# 新版本'), findsOneWidget);
      await tap('核对并替换正文');
      expect(store.rows.single, same(old));
      await t.scrollUntilVisible(
        find.text('保存记忆'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tap('保存记忆');
      final updated = store.rows.single;
      expect(updated.id, old.id);
      expect(updated.title, old.title);
      expect(updated.body, '# 新版本');
      expect(updated.subject, Subject.project);
      expect(updated.archived, isTrue);
      expect(updated.allowed, isFalse);
      expect(find.text('已保存'), findsOneWidget);
    },
  );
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
