import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'knowledge.dart';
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
    final match = RegExp(
      r'([a-fA-F0-9]{32}|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12})/?$',
    ).firstMatch(uri.path);
    if (match == null ||
        ![
          'notion.so',
          'notion.site',
        ].any((h) => uri.host == h || uri.host.endsWith('.$h'))) {
      throw const FormatException('请粘贴 Notion 页面链接');
    }
    final id = match[1]!.replaceAll('-', '');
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

class WebImport extends StatefulWidget {
  const WebImport({super.key, required this.notion, this.open});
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
  String? error;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () {
        request?.close();
        request = null;
        token.clear();
        url.clear();
        setState(() {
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

  Future<void> read() async {
    if (busy) return;
    final client = request = widget.open?.call() ?? http.Client();
    bool active() => mounted && identical(request, client);
    setState(() {
      busy = true;
      error = null;
    });
    try {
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
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '页面链接',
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
        ],
      ),
    ),
  );
}
