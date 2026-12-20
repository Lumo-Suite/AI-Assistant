import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'knowledge.dart';
import 'memory_store.dart';
import 'memory_editor.dart';
import 'notion_source.dart';
import 'office.dart';

Future<Memory> fetchPage(
  http.Client client,
  String input, {
  String? token,
}) async {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.toString().length > 2048) {
    throw const FormatException('请输入完整的 HTTPS 网址');
  }
  var target = uri;
  var source = uri;
  if (token != null) {
    if (token.trim().isEmpty || RegExp(r'\s').hasMatch(token)) {
      throw const FormatException('请输入只读集成密钥');
    }
    final id = notionPageId(input);
    if (id == null) {
      throw const FormatException('请粘贴 Notion 页面链接');
    }
    target = Uri.https('api.notion.com', '/v1/pages/$id/markdown', {
      'markdown_version': 'v2',
    });
    source = Uri.https('www.notion.so', '/$id');
  }
  final request = http.Request('GET', target)..followRedirects = false;
  if (token != null) {
    request.headers.addAll({
      'Authorization': 'Bearer $token',
      'Notion-Version': '2026-03-11',
    });
  }
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    await response.stream.listen(null).cancel();
    throw FormatException(switch (response.statusCode) {
      401 || 403 || 404 => '无法访问页面，请检查网址及读取权限',
      429 => '读取太频繁，请稍后再试',
      >= 300 && < 400 => '页面有跳转，请使用最终网址',
      _ => '页面读取失败（${response.statusCode}）',
    });
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response.stream.timeout(
    const Duration(seconds: 10),
  )) {
    if (bytes.length + chunk.length > 3 * 1024 * 1024) {
      throw const FormatException('网页内容超过 3 MB');
    }
    bytes.add(chunk);
  }
  final text = utf8.decode(bytes.takeBytes());
  String title, body;
  if (token != null) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic> ||
        data['object'] != 'page_markdown' ||
        data['id'] is! String ||
        (data['id'] as String).replaceAll('-', '').toLowerCase() !=
            source.pathSegments.single.toLowerCase()) {
      throw const FormatException('返回的 Notion 页面与链接不一致');
    }
    if (data['truncated'] != false ||
        data['markdown'] is! String ||
        data['unknown_block_ids'] is! List ||
        (data['unknown_block_ids'] as List).isNotEmpty ||
        RegExp(r'<unknown\s+url=').hasMatch(data['markdown'])) {
      throw const FormatException('页面读取不完整，请检查子页面访问权限或分段导入');
    }
    body = (data['markdown'] as String).trim();
    title = body.split('\n').first.replaceFirst(RegExp(r'^#+\s*'), '');
  } else {
    if (!(response.headers['content-type'] ?? '').toLowerCase().startsWith(
      'text/html',
    )) {
      throw const FormatException('请选择 HTML 网页');
    }
    title = html.parse(text).querySelector('title')?.text.trim() ?? '';
    body = htmlText(text);
  }
  if (body.isEmpty) throw const FormatException('没有可读取的正文');
  return Memory(
    subject: Subject.web,
    title: title.isEmpty ? source.host : title.characters.take(90).toString(),
    body: body,
    date: DateTime.now(),
    source: source.toString(),
    allowed: false,
  );
}

typedef _Page = ({Memory fetched, Memory? previous});

class WebImport extends StatefulWidget {
  const WebImport({super.key, required this.notion, this.open, this.store});
  final MemoryStore? store;
  final bool notion;
  final http.Client Function()? open;
  @override
  State<WebImport> createState() => _WebImportState();
}

class _WebImportState extends State<WebImport> {
  http.Client? request;
  late final AppLifecycleListener lifecycle;
  final url = TextEditingController(), token = TextEditingController();
  bool busy = false;
  final pages = <_Page>[];
  final issues = <String>[];
  final saved = <String>{};
  Route<bool>? preview;
  bool get batch => widget.notion && widget.store != null;
  void reset() {
    pages.clear();
    issues.clear();
    saved.clear();
  }

  String? error;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () {
        final route = preview;
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
        request?.close();
        request = null;
        token.clear();
        url.clear();
        setState(() {
          reset();
          error = busy ? '读取已取消' : null;
          busy = false;
        });
      },
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    request?.close();
    url.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> readNotion(http.Client client, bool Function() active) async {
    final inputs = const LineSplitter()
        .convert(url.text)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (inputs.isEmpty || inputs.length > 10) {
      throw const FormatException('请输入 1 至 10 个 Notion 页面链接');
    }
    final key = token.text.trim();
    if (key.isEmpty || RegExp(r'\s').hasMatch(key)) {
      throw const FormatException('请输入只读集成密钥');
    }
    final records = await widget.store!.read();
    final seen = <String>{};
    final loaded = <_Page>[];
    final failures = <String>[];
    for (final (index, input) in inputs.indexed) {
      final label = '第 ${index + 1} 条';
      final id = notionPageId(input);
      if (id == null) {
        failures.add('$label · 页面链接无效');
        continue;
      }
      if (!seen.add(id)) {
        failures.add('$label · 重复链接，已跳过');
        continue;
      }
      final matches = records
          .where((m) => notionPageId(m.source) == id)
          .toList();
      if (matches.length > 1 || matches.singleOrNull?.digest != null) {
        failures.add('$label · 已有多份记录或原件，请在本机核对');
        continue;
      }
      if (seen.length > 1) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      if (!active()) return;
      try {
        final page = await fetchPage(client, input, token: key);
        loaded.add((fetched: page, previous: matches.singleOrNull));
      } catch (e) {
        failures.add(
          '$label · ${e is FormatException && e.message.startsWith(RegExp('[一-龥]')) ? e.message : "页面读取失败"}',
        );
      }
      if (!active()) return;
    }
    if (active()) {
      pages.addAll(loaded);
      issues.addAll(failures);
    }
  }

  Future<void> review(_Page page) async {
    final previous = page.previous, fresh = page.fetched;
    final seed = previous?.change(body: fresh.body, allowed: false) ?? fresh;
    final store = widget.store!;
    final route = MaterialPageRoute<bool>(
      builder: (_) => MemoryEditor(
        seed: seed,
        save: (_, next) async {
          if (!mounted ||
              !pages.contains(page) ||
              next == null ||
              notionPageId(next.source) != notionPageId(fresh.source)) {
            throw const FormatException('来源已变更，请重新导入');
          }
          if (store is DeviceMemoryStore) {
            await store.importNotion(previous, next);
          } else {
            await store.write(previous, next);
          }
        },
      ),
    );
    preview = route;
    final done = await Navigator.push<bool>(context, route);
    preview = null;
    if (mounted && done == true && pages.contains(page)) {
      setState(() => saved.add(fresh.source));
    }
  }

  Widget pageRow(_Page page) {
    final previous = page.previous, fresh = page.fetched;
    final same = previous?.body == fresh.body;
    final done = saved.contains(fresh.source);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(previous?.title ?? fresh.title),
      subtitle: Text(
        done
            ? '已保存'
            : same
            ? '内容未变'
            : previous == null
            ? '新增 · 待核对'
            : '正文有变更 · 待核对',
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (previous != null && !same) ...[
          Text(
            previous.archived ? '本机 · 已归档' : '本机正文',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(previous.body),
          const Divider(),
        ],
        Text(
          'Notion · ${fresh.title}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Text(fresh.body),
        if (!same && !done)
          OutlinedButton.icon(
            onPressed: () => review(page),
            icon: const Icon(LucideIcons.fileSearch),
            label: Text(previous == null ? '预览新资料' : '核对并替换正文'),
          ),
      ],
    );
  }

  Future<void> read() async {
    if (busy) return;
    final client = request = widget.open?.call() ?? http.Client();
    bool active() => mounted && identical(request, client);
    setState(() {
      busy = true;
      reset();
      error = null;
    });
    try {
      if (batch) {
        await readNotion(client, active);
        return;
      }
      final result = await fetchPage(
        client,
        url.text,
        token: widget.notion ? token.text.trim() : null,
      );
      if (mounted && active() && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, result);
      }
    } catch (e) {
      if (active()) {
        setState(
          () => error =
              e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
              ? e.message
              : '页面读取失败，请检查网络及页面编码',
        );
      }
    } finally {
      if (active()) {
        client.close();
        request = null;
        setState(() {
          token.clear();
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.notion ? '导入 Notion 页面' : '导入网页')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          TextField(
            controller: url,
            enabled: !busy,
            keyboardType: batch ? TextInputType.multiline : TextInputType.url,
            maxLines: batch ? 5 : 1,
            minLines: batch ? 2 : 1,
            onChanged: (_) => setState(reset),
            autocorrect: false,
            decoration: InputDecoration(
              labelText: batch ? '页面链接 · 每行一个，最多 10 个' : '页面链接',
              hintText: 'https://',
            ),
          ),
          if (widget.notion) ...[
            const SizedBox(height: 16),
            TextField(
              controller: token,
              enabled: !busy,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: '只读集成密钥（仅本次）'),
            ),
          ],
          const SizedBox(height: 16),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (busy) const LinearProgressIndicator(),
          FilledButton.icon(
            onPressed: busy ? null : read,
            icon: const Icon(LucideIcons.fileSearch),
            label: const Text('读取并预览'),
          ),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(issue),
            ),
          for (final page in pages) pageRow(page),
        ],
      ),
    ),
  );
}
