import 'package:ai_assistant/github_page.dart';
import 'package:ai_assistant/pairing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class GithubFixture implements RemoteClient {
  final writes = <Map<String, dynamic>>[];
  bool deny = false;
  bool offline = false;
  final head = 'a' * 40, base = 'b' * 40;
  @override
  void close() {}
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> input,
  ) async {
    expect(path, 'github');
    if (input['op'] == 'list') {
      return {
        'repo': 'demo/example',
        'base': 'main',
        'branches': [
          {'name': 'main', 'sha': base},
          {'name': 'codex/task', 'sha': head},
        ],
        'issues': [
          {'number': 3, 'title': '更新流程', 'author': 'dev', 'body': 'test'},
        ],
        'pulls': [
          {
            'number': 4,
            'title': '示例',
            'author': 'dev',
            'head': 'codex/task',
            'base': 'main',
            'sha': head,
          },
        ],
      };
    }
    expect(input['repo'], 'demo/example');
    if (input['op'] == 'site') {
      return {
        'url': 'https://example.org',
        'branch': 'main',
        'sha': base,
        'public': true,
      };
    }
    if (input['op'] == 'runs') {
      return {
        'runs': [
          {
            'id': 42,
            'name': 'Pages',
            'state': 'in_progress',
            'branch': 'main',
            'sha': base,
            'watching': false,
            'completed': false,
            'url': 'https://example.org/42',
            'updated': '2026-12-18T10:00:00Z',
          },
        ],
      };
    }
    if (input['op'] == 'watch') {
      writes.add(input);
      return {'watching': input['enabled']};
    }
    if (input['op'] == 'diff') {
      return {
        'sha': head,
        'baseSha': base,
        'number': 4,
        'total': 1,
        'files': [
          {
            'name': 'main.dart',
            'status': 'modified',
            'additions': 1,
            'deletions': 0,
            'patch': '+hello',
            'partial': true,
          },
        ],
      };
    }
    writes.add(input);
    if (offline) throw StateError('lost reply');
    if (deny) throw RemoteError('Mac 未批准本次操作', false);
    return {
      'done': true,
      'action': '提交',
      'url': 'https://github.com/demo/example',
    };
  }
}

void main() {
  late GithubFixture api;
  Future<void> start(WidgetTester t) async {
    api = GithubFixture();
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: GithubPage(client: api)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label);
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets(
    'Pages preview sends reviewed version and checks runs after disconnect',
    (t) async {
      await start(t);
      await tap(t, '预览网站发布');
      expect(find.textContaining('对外公开'), findsOneWidget);
      api.offline = true;
      await tap(t, '申请发布');
      expect(api.writes.single['sha'], api.base);
      expect(api.writes.single['url'], 'https://example.org');
      expect(find.text('申请发布'), findsNothing);
      expect(find.text('发布结果不确定，请查看运行记录'), findsOneWidget);
      api.offline = false;
      await tap(t, '查看运行');
      await tap(t, 'Pages');
      await tap(t, '监控至结束');
      expect(api.writes.last['runId'], 42);
      expect(api.writes.last['enabled'], isTrue);
      await tap(t, '停止监控');
      expect(api.writes.last['enabled'], isFalse);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('a lost response requires reconciliation before a second write', (
    t,
  ) async {
    await start(t);
    api.offline = true;
    await tap(t, '新建 Issue');
    await t.enterText(find.byType(TextField).first, '审查');
    await tap(t, '提交给 Mac 审批');
    expect(find.text('提交给 Mac 审批'), findsNothing);
    expect(find.text('审查'), findsOneWidget);
    await tap(t, '返回仓库核对');
    expect(api.writes, hasLength(1));
  });
  testWidgets(
    'a denied issue preserves its draft and a successful submit shows its URL',
    (t) async {
      await start(t);
      await tap(t, '新建 Issue');
      await t.enterText(find.byType(TextField).first, '小屏测试');
      await t.enterText(find.byType(TextField).last, '复现内容');
      api.deny = true;
      await tap(t, '提交给 Mac 审批');
      expect(find.text('Mac 未批准本次操作'), findsOneWidget);
      expect(find.text('复现内容'), findsOneWidget);
      api.deny = false;
      await tap(t, '提交给 Mac 审批');
      expect(api.writes.last['title'], '小屏测试');
      expect(api.writes.last['body'], '复现内容');
      expect(find.text('提交成功'), findsOneWidget);
      await tap(t, '完成');
      expect(find.text('开放的 PR · 1'), findsOneWidget);
    },
  );
  testWidgets(
    'review uses commits rendered on the phone and shows partial diffs',
    (t) async {
      await start(t);
      await tap(t, '#4 · 示例');
      await tap(t, 'main.dart');
      expect(find.text('文件差异不完整'), findsOneWidget);
      await t.enterText(find.byType(TextField), '请补充测试');
      await tap(t, '提交给 Mac 审批');
      expect(api.writes.single['number'], 4);
      expect(api.writes.single['sha'], api.head);
      expect(api.writes.single['baseSha'], api.base);
      expect(api.writes.single['op'], 'comment');
    },
  );
}
