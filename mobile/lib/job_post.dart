import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

typedef JobPost = ({String title, String link, String description});

Future<JobPost> fetchJob(http.Client client, String link) async {
  final uri = Uri.tryParse(link.trim());
  final match = RegExp(r'^/([a-zA-Z0-9_-]{1,80})/jobs/([0-9]{1,16})$')
      .firstMatch(uri?.path ?? '');
  if (uri == null ||
      uri.scheme != 'https' ||
      !const {
        'job-boards.greenhouse.io',
        'boards.greenhouse.io',
      }.contains(uri.host) ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      match == null) {
    throw const FormatException('请输入 Greenhouse 公开职位链接');
  }
  final board = match[1]!, id = match[2]!;
  final endpoint = Uri.https(
    'boards-api.greenhouse.io',
    '/v1/boards/$board/jobs/$id',
  );
  final response = await client
      .send(http.Request('GET', endpoint)..followRedirects = false)
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) {
    throw const FormatException('职位不可用或已下架');
  }
  final bytes = <int>[];
  await for (final chunk in response.stream.timeout(
    const Duration(seconds: 10),
  )) {
    if (bytes.length + chunk.length > 1024 * 1024) {
      throw const FormatException('职位资料过大');
    }
    bytes.addAll(chunk);
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map ||
      data['id'].toString() != id ||
      data['title'] is! String ||
      data['content'] is! String) {
    throw const FormatException('职位信息不完整');
  }
  final title = (data['title'] as String).trim();
  final content = html.parseFragment(data['content'] as String).text ?? '';
  final doc = html.parseFragment(content);
  for (final e in doc.querySelectorAll('li,p,h1,h2,h3,br')) {
    e.append(html.parseFragment('\n'));
  }
  final text = (doc.text ?? '').trim();
  if (title.isEmpty || text.isEmpty) throw const FormatException('职位信息不完整');
  return (
    title: title,
    link: 'https://job-boards.greenhouse.io/$board/jobs/$id',
    description: text,
  );
}
