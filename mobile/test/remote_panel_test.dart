import 'package:ai_assistant/pairing.dart';
import 'package:ai_assistant/remote.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Fixture implements RemoteClient {
  Fixture(this.origin);
  final String origin;
  final sent = <String>[];
  final tables = <Map<String, dynamic>>[];
  bool closed = false, drop = false;
  int revision = 0;
  final queue = <Map<String, dynamic>>[];
  @override
  void close() => closed = true;
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    if (path == 'pair') return {};
    if (path == 'table') {
      tables.add(body);
      queue.add({'taskId': body['id'], 'text': '网页表格'});
      revision++;
    }
    if (path == 'start') {
      expect(body['enqueue'], isTrue);
      sent.add(body['text']);
      queue.add({'taskId': body['id'], 'text': body['text']});
      revision++;
      if (drop) {
        drop = false;
        throw StateError('lost reply');
      }
    }
    if (path == 'cancel') {
      queue.removeWhere((q) => q['taskId'] == body['id']);
      revision++;
    }
    if (body['revision'] == revision) return {'unchanged': true};
    return {
      'revision': revision,
      'project': '同名项目',
      'text': '正在运行 $origin',
      'personal': false,
      'tables': true,
      'status': '执行中',
      'taskId': 'active',
      'changes': [],
      'verification': '',
      'steps': ['等待项目检查'],
      'result': '',
      'queue': [...queue],
      'recent': [],
    };
  }
}

void main() {
  testWidgets(
    'phone requests a table from the selected project without losing a draft',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final draft = TextEditingController(text: '项目草稿');
      final client = Fixture('https://192.168.1.1:4444');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemotePanel(
              draft: draft,
              saveResult: (_) {},
              splitResult: (_) {},
              createClient: (_) => client,
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        final item = find.text(text);
        await t.ensureVisible(item);
        await t.pump(const Duration(milliseconds: 50));
        await t.tap(item);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        await t.pump();
      }

      await tap('输入配对链接');
      await t.enterText(
        find.byType(TextField).last,
        '${client.origin}/#${"a" * 32}.${"b" * 64}',
      );
      await tap('配对');
      await tap('网页表格转 CSV');
      await t.enterText(
        find.byType(TextFormField).first,
        'https://example.org/report?query=test',
      );
      await tap('申请导出表格');
      expect(client.tables, isEmpty);
      expect(find.textContaining('不能含查询参数'), findsOneWidget);
      await t.enterText(
        find.byType(TextFormField).first,
        'https://example.org/report',
      );
      await t.enterText(find.byType(TextFormField).last, '2');
      await tap('申请导出表格');
      expect(client.tables.single['url'], 'https://example.org/report');
      expect(client.tables.single['index'], 2);
      expect(client.tables.single['enqueue'], isTrue);
      expect(draft.text, '项目草稿');
      expect(client.sent, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      draft.dispose();
    },
  );
  testWidgets(
    'multiple computers keep drafts and request acknowledgements isolated',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final draft = TextEditingController(text: '一号草稿');
      final clients = <Fixture>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemotePanel(
              draft: draft,
              saveResult: (_) {},
              splitResult: (_) {},
              createClient: (pair) {
                final client = Fixture(pair.origin);
                clients.add(client);
                return client;
              },
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pump(const Duration(milliseconds: 50));
        await t.tap(f);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        await t.pump();
      }

      Future<void> pair(int index) async {
        await tap(find.text('输入配对链接'));
        await t.enterText(
          find.byType(TextField).last,
          'https://192.168.1.$index:4444/#${"a" * 32}.${"b" * 64}',
        );
        await tap(find.text('配对'));
        await t.pump(const Duration(milliseconds: 300));
      }

      await pair(1);
      expect(draft.text, '一号草稿');
      await tap(find.byTooltip('添加电脑'));
      expect(draft.text, isEmpty);
      await pair(2);
      draft.text = '二号草稿';
      await t.pump();
      await tap(find.textContaining('192.168.1.2:4444').first);
      await tap(find.textContaining('1 · 同名项目').last);
      expect(draft.text, '一号草稿');
      clients.first.drop = true;
      await tap(find.text('加入队列'));
      expect(find.text('网络中断，正在重连'), findsOneWidget);
      expect(clients.first.sent, ['一号草稿']);
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(draft.text, isEmpty);
      expect(find.text('排队 1 · 一号草稿'), findsOneWidget);
      await tap(find.byTooltip('取消排队'));
      expect(clients.first.queue, isEmpty);
      await tap(find.textContaining('1 · 同名项目').first);
      await tap(find.textContaining('2 · 同名项目').last);
      expect(draft.text, '二号草稿');
      expect(clients.last.sent, isEmpty);
      await tap(find.byTooltip('断开本机连接'));
      await tap(find.text('断开'));
      expect(clients.last.closed, isTrue);
      expect(clients.first.closed, isFalse);
      await t.pumpWidget(const SizedBox());
      expect(clients.first.closed, isTrue);
      draft.dispose();
    },
  );
}
