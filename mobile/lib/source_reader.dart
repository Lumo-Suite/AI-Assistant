import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:html/dom.dart' show Text;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

Uri sourceUri(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty ||
      uri.port != 443 ||
      value.length > 2048 ||
      !RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}$').hasMatch(uri.host) ||
      uri.host.endsWith('.local') ||
      uri.host.endsWith('.localhost')) {
    throw const FormatException('请输入公开的 HTTPS 网址');
  }
  return uri.removeFragment();
}

String _short(String value, int limit) => String.fromCharCodes(
  value.trim().replaceAll(RegExp(r'\s+'), ' ').runes.take(limit),
);
String _digest(String value) => sha256.convert(utf8.encode(value)).toString();

class Observation {
  const Observation(
    this.key,
    this.title,
    this.summary,
    this.link,
    this.published,
  );
  final String key, title, summary, link, published;
  Map<String, dynamic> toJson() => {
    'key': key,
    'title': title,
    'summary': summary,
    'link': link,
    'published': published,
  };
  factory Observation.decode(Map<String, dynamic> m) => Observation(
    m['key'],
    m['title'],
    m['summary'],
    m['link'],
    m['published'],
  );
}

typedef Reading = ({
  List<Observation> rows,
  bool page,
  List<String> paragraphs,
});

Future<({String text, String? type})> publicDocument(
  http.Client client,
  Uri source,
) async {
  final uri = sourceUri(source.toString());
  final request = http.Request('GET', uri)..followRedirects = false;
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    await response.stream.listen(null).cancel();
    throw FormatException(
      response.statusCode >= 300 && response.statusCode < 400
          ? '来源有跳转，请使用最终网址'
          : '来源暂不可用（${response.statusCode}）',
    );
  }
  final bytes = BytesBuilder(copy: false);
  final parts = StreamIterator(response.stream);
  try {
    while (await parts.moveNext().timeout(const Duration(seconds: 5))) {
      final part = parts.current;
      if (bytes.length + part.length > 2 * 1024 * 1024) {
        throw const FormatException('来源超过 2 MB');
      }
      bytes.add(part);
    }
  } finally {
    await parts.cancel();
  }
  final text = utf8.decode(bytes.takeBytes());
  final type = response.headers['content-type']
      ?.split(';')
      .first
      .trim()
      .toLowerCase();
  return (text: text, type: type);
}

Future<Reading> readSource(
  http.Client client,
  Uri source,
  List<String> keywords, {
  List<String> previous = const [],
}) async {
  final uri = sourceUri(source.toString());
  final (:text, :type) = await publicDocument(client, uri);
  bool match(String value) =>
      keywords.isEmpty ||
      keywords.any((k) => value.toLowerCase().contains(k.toLowerCase()));
  if (type == 'text/html') {
    final doc = html.parse(text);
    for (final tag in doc.querySelectorAll(
      'script,style,noscript,svg,iframe,template,nav,footer,header',
    )) {
      tag.remove();
    }
    final root = doc.querySelector('main') ?? doc.body;
    final title = _short(doc.querySelector('title')?.text ?? '', 150);
    final lines = root?.querySelectorAll('p,li,h1,h2,h3,h4,tr,br') ?? [];
    for (final el in lines) {
      el.append(Text('\n'));
    }
    final body = (root?.text ?? '')
        .split('\n')
        .map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
        .where((s) => s.isNotEmpty)
        .toList();
    if (body.isEmpty) throw const FormatException('未找到网页正文');
    final filtered = match(title) ? body : body.where(match).toList();
    if (filtered.isEmpty) {
      return (page: true, rows: <Observation>[], paragraphs: <String>[]);
    }
    final content = filtered.join('\n');
    final old = previous.toSet();
    final hashes = <String>[];
    final changed = <String>[];
    for (final line in filtered.take(500)) {
      final hash = _digest(line).substring(0, 20);
      hashes.add(hash);
      if (!old.contains(hash)) changed.add(line);
    }
    return (
      page: true,
      paragraphs: hashes,
      rows: [
        Observation(
          _digest('$title\n$content'),
          title.isEmpty ? uri.host : title,
          _short(changed.isEmpty ? content : changed.join(' '), 400),
          uri.toString(),
          '',
        ),
      ],
    );
  }
  if (RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(text)) {
    throw const FormatException('不支持包含外部声明的订阅');
  }
  final root = XmlDocument.parse(text).rootElement;
  final atom = root.name.local == 'feed';
  if (!atom && !['rss', 'RDF'].contains(root.name.local)) {
    throw const FormatException('仅支持 RSS、Atom 和 HTML 网页');
  }
  final entries = root.descendantElements.where(
    (n) => n.name.local == (atom ? 'entry' : 'item'),
  );
  final result = <Observation>[];
  final unique = <String>{};
  for (final entry in entries.take(200)) {
    String field(String key) =>
        entry.childElements
            .where((n) => n.name.local == key)
            .firstOrNull
            ?.innerText
            .trim() ??
        '';
    final title = _short(field('title'), 180);
    final description = atom
        ? (field('summary').isEmpty ? field('content') : field('summary'))
        : field('description');
    final summary = html.parseFragment(description).text ?? '';
    if (title.isEmpty || !match('$title $summary')) continue;
    final raw = atom
        ? entry.childElements
                  .where(
                    (e) =>
                        e.name.local == 'link' &&
                        [null, 'alternate'].contains(e.getAttribute('rel')),
                  )
                  .firstOrNull
                  ?.getAttribute('href') ??
              ''
        : field('link');
    var link = uri;
    if (raw.isNotEmpty) {
      try {
        link = sourceUri(uri.resolve(raw).toString());
      } on FormatException {
        // Keep the subscribed source as the fallback link.
      }
    }
    final identity = field(atom ? 'id' : 'guid');
    final key = _digest(
      identity.isNotEmpty
          ? identity
          : link == uri
          ? title
          : link.toString(),
    );
    if (!unique.add(key)) continue;
    final date = atom ? field('published') : field('pubDate');
    result.add(
      Observation(
        key,
        title,
        _short(summary, 300),
        link.toString(),
        _short(date.isEmpty ? field(atom ? 'updated' : 'date') : date, 80),
      ),
    );
    if (result.length == 50) break;
  }
  return (page: false, rows: result, paragraphs: <String>[]);
}
