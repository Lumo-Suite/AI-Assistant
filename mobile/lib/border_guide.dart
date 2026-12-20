import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

const countries = {
  'JP': '日本',
  'SG': '新加坡',
  'GB': '英国',
  'US': '美国',
  'CA': '加拿大',
  'AU': '澳大利亚',
  'SCHENGEN': '申根区',
};
const _schengen = {
  'AT',
  'BE',
  'BG',
  'HR',
  'CZ',
  'DK',
  'EE',
  'FI',
  'FR',
  'DE',
  'GR',
  'HU',
  'IS',
  'IT',
  'LV',
  'LI',
  'LT',
  'LU',
  'MT',
  'NL',
  'NO',
  'PL',
  'PT',
  'RO',
  'SK',
  'SI',
  'ES',
  'SE',
  'CH',
};
String? borderRegion(String? country) => _schengen.contains(country)
    ? 'SCHENGEN'
    : countries.containsKey(country)
    ? country
    : null;
const borderSources = {
  'JP': {
    '日本外务省 · 签证': 'https://www.mofa.go.jp/j_info/visit/visa/index.html',
    '日本数字厅 · Visit Japan Web':
        'https://www.digital.go.jp/en/policies/visit_japan_web',
  },
  'SG': {
    '新加坡 ICA · 入境': 'https://www.ica.gov.sg/information-and-e-services/entry-and-departure/entering-singapore/entry-requirements',
    '新加坡 ICA · 过境': 'https://www.ica.gov.sg/information-and-e-services/entry-and-departure/entering-singapore/transit-through-singapore',
  },
  'GB': {
    '英国政府 · 签证与转机': 'https://www.gov.uk/check-uk-visa',
    '英国政府 · 入境': 'https://www.gov.uk/uk-border-control',
    '英国政府 · 过境': 'https://www.gov.uk/transit-visa',
  },
  'US': {
    '美国政府 · 旅游签证': 'https://www.usa.gov/tourist-visa',
    '美国政府 · 免签计划与 ESTA': 'https://www.usa.gov/visa-waiver-esta',
    '美国国务院 · 签证': 'https://travel.state.gov/content/travel/en/us-visas.html',
    '美国国务院 · 过境': 'https://travel.state.gov/content/travel/en/us-visas/other-visa-categories/transit.html',
  },
  'CA': {
    '加拿大移民部 · 访客签证': 'https://www.canada.ca/en/immigration-refugees-citizenship/services/visit-canada/eligibility.html',
    '加拿大移民部 · 过境': 'https://www.canada.ca/en/immigration-refugees-citizenship/services/visit-canada/transit.html',
  },
  'AU': {
    '澳大利亚内政部 · 签证':
        'https://immi.homeaffairs.gov.au/visas/getting-a-visa/visa-finder',
  },
  'SCHENGEN': {
    '欧盟委员会 · 签证与机场过境': 'https://home-affairs.ec.europa.eu/policies/schengen/schengen-visas/applying-schengen-visa_en',
  },
};

String _clean(String value) =>
    value.replaceAll('\u200b', '').trim().replaceAll(RegExp(r'\s+'), ' ');

String _listText(dom.Element list) {
  final items = <String>[];
  final line = StringBuffer();
  void flush() {
    final text = _clean(line.toString());
    if (text.isNotEmpty) items.add(text);
    line.clear();
  }

  void visit(dom.Node node, int depth) {
    if (node is dom.Text) {
      line.write(node.data);
      return;
    }
    if (node is! dom.Element) return;
    if (node.localName == 'li') {
      flush();
      line.write(depth == 0 ? '• ' : '◦ ');
      depth++;
    }
    if (node.localName == 'p' || node.localName == 'br') line.write(' ');
    for (final child in node.nodes) {
      visit(child, depth);
    }
  }

  visit(list, 0);
  flush();
  return items.join('\n');
}

Iterable<String> _passages(dom.Element body) sync* {
  // A condition can be meaningless without all its exceptions and qualifiers.
  final grouped = <dom.Element>{};
  for (final el in body.querySelectorAll('p,li,td')) {
    if (grouped.contains(el) || el.querySelector('li,p,td') != null) continue;
    final lead = _clean(el.text);
    if (lead.isEmpty) continue;
    final list = el.nextElementSibling;
    if (el.localName == 'p' &&
        list != null &&
        (list.localName == 'ul' || list.localName == 'ol') &&
        !RegExp(r'[.!?]$').hasMatch(lead)) {
      grouped.addAll(list.querySelectorAll('p,li,td'));
      final items = _listText(list);
      if (items.isNotEmpty) yield '$lead\n$items';
    } else if (!lead.endsWith(':')) {
      yield lead;
    }
  }
}

String? _date(int year, int month, int day) {
  final date = DateTime.utc(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date.toIso8601String().substring(0, 10);
}

String? _published(String raw) {
  final value = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:T.*)?$').firstMatch(value);
  if (iso != null && value.length <= 40 && DateTime.tryParse(value) != null) {
    if (_date(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!)) !=
        null) {
      return value;
    }
    return null;
  }
  final au = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})(?: \d{1,2}:\d\d [AP]M)?$')
      .firstMatch(value);
  if (au != null) {
    return _date(int.parse(au[3]!), int.parse(au[2]!), int.parse(au[1]!));
  }
  const months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec',
  ];
  final en = RegExp(
    r'^(?:Last updated:? )?(?:(\d{1,2}) ([a-z]{3,9})|([a-z]{3,9}) (\d{1,2}),) (\d{4})$',
    caseSensitive: false,
  ).firstMatch(value);
  if (en == null) return null;
  final month =
      months.indexOf((en[2] ?? en[3]!).substring(0, 3).toLowerCase()) + 1;
  return _date(int.parse(en[5]!), month, int.parse(en[1] ?? en[4]!));
}

class BorderGuide {
  BorderGuide(
    this.url,
    this.updated,
    this.checked,
    this.paragraphs, {
    this.chinese,
  });
  final String url;
  final String? updated;
  final DateTime checked;
  final List<String> paragraphs;
  final List<String>? chinese;

  BorderGuide translated(List<String>? lines) {
    if (lines != null &&
        (lines.length != paragraphs.length ||
            lines.any((s) => s.trim().isEmpty || s.length > 6000))) {
      throw const FormatException('译文不完整或过长，请分段核对');
    }
    return BorderGuide(url, updated, checked, paragraphs, chinese: lines);
  }

  BorderGuide refreshed(BorderGuide next) =>
      url == next.url &&
          updated == next.updated &&
          paragraphs.length == next.paragraphs.length &&
          paragraphs.indexed.every(
            (item) => next.paragraphs[item.$1] == item.$2,
          )
      ? next.translated(chinese)
      : next;
  Map<String, dynamic> toJson() => {
    'url': url,
    'updated': updated,
    'checked': checked.toIso8601String(),
    'paragraphs': paragraphs,
    if (chinese != null) 'chinese': chinese,
  };
  factory BorderGuide.decode(Map<String, dynamic> value) {
    final original = BorderGuide(
      value['url'],
      value['updated'],
      DateTime.parse(value['checked']),
      List<String>.from(value['paragraphs']),
    );
    final lines = value['chinese'];
    if (lines is! List || lines.any((line) => line is! String)) return original;
    try {
      return original.translated(List<String>.from(lines));
    } on FormatException {
      return original;
    }
  }
}

Future<BorderGuide> fetchBorder(http.Client client, String link) async {
  if (!borderSources.values.any((links) => links.containsValue(link))) {
    throw const FormatException('未知官方来源');
  }
  final response = await client
      .send(http.Request('GET', Uri.parse(link))..followRedirects = false)
      .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200 ||
      !(response.headers['content-type'] ?? '').toLowerCase().contains(
        'text/html',
      )) {
    await response.stream.listen(null).cancel();
    throw FormatException('未能读取官方页面（${response.statusCode}），请打开原文核实');
  }
  final bytes = BytesBuilder(copy: false);
  await response.stream.timeout(const Duration(seconds: 6)).forEach((part) {
    if (part.length + bytes.length > 2 * 1024 * 1024) {
      throw const FormatException('网页较大，请打开原文核实');
    }
    bytes.add(part);
  });
  final doc = html.parse(utf8.decode(bytes.takeBytes()));
  String? updated;
  for (final selector in [
    'meta[name="govuk:public-updated-at"]',
    'meta[property="article:modified_time"]',
    'meta[name="last-modified"]',
    'meta[name="dcterms.modified"]',
  ]) {
    final date = doc.querySelector(selector)?.attributes['content'] ?? '';
    updated = _published(date);
    if (updated != null) break;
  }
  final host = Uri.parse(link).host;
  if (host == 'home-affairs.ec.europa.eu' && updated == null) {
    for (final el in doc.querySelectorAll(
      'script[type="application/ld+json"]',
    )) {
      try {
        final value = jsonDecode(el.text);
        if (value is! Map || value['@graph'] is! List) continue;
        for (final node in value['@graph'] as List) {
          if (node is Map &&
              node['@type'] == 'CreativeWork' &&
              node['url'] == link.replaceFirst(RegExp(r'_en$'), '') &&
              node['dateModified'] is String) {
            updated ??= _published(node['dateModified']);
          }
        }
      } on FormatException {
        continue;
      }
    }
  }
  final selector = switch (host) {
    'www.ica.gov.sg' => 'footer .copyright .next-line',
    'immi.homeaffairs.gov.au' => '#pageModified',
    'www.usa.gov' => '#last-updated',
    _ => null,
  };
  if (selector != null) {
    updated ??= _published(doc.querySelector(selector)?.text ?? '');
  }
  if (host == 'www.ica.gov.sg') {
    for (final panel in doc.querySelectorAll(
      'main .content-block-accordion__panel[hidden][role="region"]',
    )) {
      final trigger = doc.getElementById(
        panel.attributes['aria-labelledby'] ?? '',
      );
      if (trigger?.localName == 'button' &&
          panel.id.isNotEmpty &&
          trigger?.attributes['aria-controls'] == panel.id) {
        panel.attributes.remove('hidden');
      }
    }
  }
  // Some government sites place the entire main article inside a form.
  final root = doc.querySelector('main') ?? doc.body;
  for (final el in doc.querySelectorAll(
    'script,style,noscript,header,nav,footer,aside,svg,[hidden],.breadcrumb,input,textarea,select,button',
  )) {
    el.remove();
  }
  for (final form in root?.querySelectorAll('form') ?? []) {
    form.remove();
  }
  final body =
      doc.querySelector('main,article,#main-content,.main-content') ?? doc.body;
  final lines = <String>{};
  if (body == null) throw const FormatException('没有可核对的正文，请查看官方原文');
  for (final text in _passages(body)) {
    if (text.length < 28 ||
        text.length > 1500 ||
        !RegExp(
          r'passport|travel document|visa|transit|immigration|entry|arriv|border|validity|electronic travel|\b(?:esta|eta)\b',
          caseSensitive: false,
        ).hasMatch(text)) {
      continue;
    }
    lines.add(text);
  }
  if (lines.isEmpty) throw const FormatException('没有可核对的正文，请查看官方原文');
  // Keep relevant transit guidance even when a long visa article leads with other topics.
  final chosen = <String>{
    ...lines
        .where(
          (s) => RegExp(r'airport transit', caseSensitive: false).hasMatch(s),
        )
        .take(3),
    ...lines
        .where(
          (s) => RegExp(
            r'passport|travel document',
            caseSensitive: false,
          ).hasMatch(s),
        )
        .take(3),
    ...lines,
  }.take(12).toSet();
  return BorderGuide(
    link,
    updated,
    DateTime.now(),
    lines.where(chosen.contains).toList(),
  );
}
