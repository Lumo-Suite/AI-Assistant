import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/agenda.dart';
import 'package:ai_assistant/automation.dart';
import 'package:ai_assistant/build_feed.dart';
import 'package:ai_assistant/remote.dart';
import 'package:ai_assistant/workflows.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _port = int.fromEnvironment('BUILD_FIXTURE_PORT');

class _FixturePreferences extends SharedPreferencesAsync {
  final prefix = 'test.build.$_port.${DateTime.now().microsecondsSinceEpoch}.';
  @override
  Future<String?> getString(String key) => super.getString(prefix + key);
  @override
  Future<void> setString(String key, String value) =>
      super.setString(prefix + key, value);
  @override
  Future<List<String>?> getStringList(String key) =>
      super.getStringList(prefix + key);
  @override
  Future<void> setStringList(String key, List<String> value) =>
      super.setStringList(prefix + key, value);
  Future<void> cleanUp() async {
    for (final key in [Agenda.key, failureKey]) {
      await super.remove(prefix + key);
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('paired phone submits a build and retries after failure', (
    t,
  ) async {
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
    final request = await http.getUrl(
      Uri.parse('http://127.0.0.1:$_port/pair'),
    );
    final response = await request.close();
    expect(response.statusCode, 200);
    final link = await utf8.decoder.bind(response).join();
    final feed = BuildFeed();
    final draft = TextEditingController();
    final prefs = _FixturePreferences();
    addTearDown(prefs.cleanUp);
    final agenda = Agenda(prefs);
    agenda.workflows = Workflows.load(agenda)
        .put(const Rule(Trigger.build, automatic: true, remoteBuilds: true))
        .toJson();
    final actions = <Future<int>>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: RemotePanel(
              draft: draft,
              buildFeed: feed,
              onBuildFailure: () => actions.add(
                autoRun(
                  agenda,
                  ready: () => true,
                  accounts: () async => [],
                  builds: feed,
                ),
              ),
              saveResult: (_) {},
              splitResult: (_) {},
            ),
          ),
        ),
      ),
    );
    Future<void> waitFor(Finder f) async {
      for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
      expect(f, findsWidgets);
    }

    Future<void> tap(Finder f) async {
      await waitFor(f);
      await t.ensureVisible(f.first);
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    await tap(find.text('输入配对链接'));
    await t.enterText(find.byType(TextField).last, link);
    await t.tap(find.text('配对'));
    await waitFor(find.text('申请构建 · Node 项目'));
    final submit = find.text('申请构建 · Node 项目');
    await t.ensureVisible(submit);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(submit);
    await waitFor(find.text('构建失败'));
    expect(await actions.single, 1);
    expect(agenda.entries.single.title, contains('Node'));
    expect(feed.active(DateTime.now()), hasLength(1));
    final restored = Agenda(prefs);
    await restored.read();
    expect(restored.entries.single.id, agenda.entries.single.id);
    Future<int> replay() => autoRun(
      restored,
      ready: () => true,
      accounts: () async => [],
      builds: feed,
    );
    expect(await replay(), 0);
    final rules = Workflows.load(restored);
    await rules.undo(restored, rules.runs.single);
    await restored.read();
    expect(restored.entries, isEmpty);
    expect(Workflows.load(restored).runs.single.undone, isTrue);
    expect(await replay(), 0);
    await t.scrollUntilVisible(
      find.text('本次任务 · 1'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(find.text('本次任务 · 1'));
    final failedJob = find.byWidgetPredicate(
      (w) =>
          w is ExpansionTile &&
          w.subtitle is Text &&
          (w.subtitle as Text).data?.startsWith('构建失败 · ') == true,
    );
    await tap(
      find.descendant(of: failedJob, matching: find.text('构建 · Node 项目')),
    );
    await tap(find.text('重试任务'));
    await t.tap(find.text('重新提交'));
    await t.pump(const Duration(milliseconds: 450));
    await t.drag(find.byType(ListView).last, const Offset(0, 1600));
    await waitFor(find.text('构建通过'));
    final hash = sha256.convert(utf8.encode('verified artifact')).toString();
    await waitFor(
      find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            w.data?.contains('dist/index.html · 17 B') == true &&
            w.data!.contains(hash),
      ),
    );
    expect(actions, hasLength(1));
    expect(feed.active(DateTime.now()), isEmpty);
    await tap(find.text('网页表格转 CSV'));
    await t.enterText(
      find.byType(TextFormField).first,
      'https://example.org/report',
    );
    await t.tap(find.text('申请导出表格'));
    await t.pump(const Duration(milliseconds: 450));
    await waitFor(find.text('允许本次写入'));
    expect(
      find.byWidgetPredicate(
        (w) => w is SelectableText && w.data?.contains('"交通","75"') == true,
      ),
      findsWidgets,
    );
    await t.ensureVisible(find.text('允许本次写入'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('允许本次写入'));
    final csvHash = sha256
        .convert(utf8.encode('\uFEFF"类别","总计"\r\n"交通","75"\r\n'))
        .toString();
    await waitFor(
      find.byWidgetPredicate(
        (w) => w is SelectableText && w.data?.contains(csvHash) == true,
      ),
    );
    expect(actions, hasLength(1));
    await t.pumpWidget(const SizedBox());
    draft.dispose();
  }, skip: _port == 0);
}
