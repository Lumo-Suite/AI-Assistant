import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_assistant/knowledge.dart';
import 'package:ai_assistant/office.dart';
import 'package:ai_assistant/office_export.dart';
import 'package:ai_assistant/web_import.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('private file retains digest without indexing names or contents', () {
    for (final (magic, ext) in [
      (ascii.encode('%PDF-1.6'), 'pdf'),
      (<int>[255, 216, 255], 'jpg'),
      (<int>[137, 80, 78, 71, 13, 10, 26, 10], 'png'),
      (ascii.encode('0000ftypheic'), 'heic'),
    ]) {
      final bytes = Uint8List.fromList([
        ...magic,
        ...utf8.encode('secret document'),
      ]);
      final m = privateOriginal(bytes);
      expect(m.searchable, isFalse);
      expect(m.digest, privateOriginal(bytes).digest);
      expect(m.fileName, '原件.$ext');
      expect(m.source, isEmpty);
      expect(jsonEncode(m), isNot(contains('secret document')));
    }
    for (final invalid in [
      Uint8List(0),
      Uint8List(256),
      Uint8List(maxFileSize + 1),
    ]) {
      expect(() => privateOriginal(invalid), throwsFormatException);
    }
  });
  const page =
      'https://www.notion.so/Test-0123456789abcdef0123456789abcdef?pvs=1';
  const complete = {
    'object': 'page_markdown',
    'id': '01234567-89ab-cdef-0123-456789abcdef',
    'markdown': '# 合同资料\n工作内容',
    'truncated': false,
    'unknown_block_ids': <String>[],
  };
  test(
    'Notion rejects unrelated pages and missing or inaccessible blocks',
    () async {
      for (final data in [
        {...complete, 'object': 'page'},
        {...complete, 'id': '01234567-89ab-cdef-0123-456789abcdee'},
        {...complete, 'truncated': true},
        {
          ...complete,
          'unknown_block_ids': ['unloaded'],
        },
        {...complete}..remove('unknown_block_ids'),
        {
          ...complete,
          'markdown':
              'partial\n<unknown url="https://example.org" alt="unsupported"/>',
        },
      ]) {
        final client = MockClient(
          (_) async => http.Response.bytes(utf8.encode(jsonEncode(data)), 200),
        );
        await expectLater(
          fetchPage(client, page, token: 'one-time'),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'Notion uses the fixed API host and drops credentials after import',
    () async {
      final client = MockClient((req) async {
        expect(req.url.host, 'api.notion.com');
        expect(
          req.url.path,
          '/v1/pages/0123456789abcdef0123456789abcdef/markdown',
        );
        expect(req.headers['Authorization'], 'Bearer one-time');
        expect(req.headers['Notion-Version'], '2026-03-11');
        expect(req.url.queryParameters['markdown_version'], 'v2');
        expect(req.followRedirects, isFalse);
        return http.Response.bytes(utf8.encode(jsonEncode(complete)), 200);
      });
      final m = await fetchPage(client, page, token: 'one-time');
      expect(m.title, '合同资料');
      expect(m.allowed, isFalse);
      expect(jsonEncode(m), isNot(contains('one-time')));
      expect(m.source, isNot(contains('pvs')));
      await expectLater(
        fetchPage(
          client,
          page.replaceAll('www.notion.so', 'evilnotion.so'),
          token: 'one-time',
        ),
        throwsFormatException,
      );
    },
  );
  test('reject truncation, errors, redirects and credential URLs', () async {
    for (final status in [200, 302, 401, 404, 429]) {
      final client = MockClient(
        (_) async =>
            http.Response('{"truncated":true,"markdown":"partial"}', status),
      );
      await expectLater(
        fetchPage(client, page, token: 'test'),
        throwsFormatException,
      );
    }
    final client = MockClient((req) async {
      expect(req.headers['Authorization'], isNull);
      return http.Response.bytes(
        utf8.encode('<title>出差</title><p>订单详情</p>'),
        200,
        headers: {'content-type': 'text/html'},
      );
    });
    expect((await fetchPage(client, 'https://example.org')).body, '订单详情');
    await expectLater(
      fetchPage(client, 'https://user:pass@example.org'),
      throwsFormatException,
    );
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  final sample = Memory(
    subject: Subject.document,
    title: '项目 & <书面记录>',
    date: DateTime(2026, 12, 18),
    body:
        '东京出差 & A<B\n=SUM(1,2)\t金额\n${List.generate(23, (i) => "第$i行").join("\n")}',
  );
  for (final ext in exportExtensions) {
    test('generate Chinese $ext and preserve text on import', () async {
      final bytes = await exportDocument(sample, ext);
      if (ext == 'pdf') {
        expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
        expect(bytes.length, greaterThan(2048));
        return;
      }
      final m = await importFile('资料.$ext', bytes);
      expect(m.body, contains(sample.title));
      expect(m.body, contains('东京出差 & A<B'));
      expect(m.body, contains('=SUM(1,2)'));
      expect(m.body.indexOf('第22行'), greaterThan(m.body.indexOf('第9行')));
      expect(m.allowed, isFalse);
      expect(m.change(title: '改名').digest, m.digest);
      expect(m.digest, hasLength(64));
    });
  }
  test(
    'classify and keep imports private until reviewed, archive and restore',
    () async {
      final m = await importFile(
        '凭证.html',
        utf8.encode('<p>购买凭证</p><script>hidden()</script><p>保修 &amp; 退货</p>'),
      );
      expect(m.subject, Subject.purchase);
      expect(m.body, '购买凭证\n保修 & 退货');
      final active = m.change(allowed: true);
      final archived = active.change(archived: true);
      final rows = library(memories: [m, archived], entries: []);
      expect(rows, isEmpty);
      expect(
        LibraryQuery('').search([
          Citation(
            Origin.purchase,
            archived.id,
            null,
            '',
            '',
            '',
            memory: archived,
          ),
        ]),
        isEmpty,
      );
      expect(
        Memory.decode(jsonDecode(jsonEncode(archived)))
            .change(archived: false)
            .searchable,
        isTrue,
      );
      expect(classifyFile('航班.txt', ''), Subject.travel);
      expect(classifyFile('合同.md', ''), Subject.contract);
    },
  );
  test('reject malformed or excessive files', () async {
    for (final ext in ['xlsx', 'docx', 'pptx', 'exe']) {
      await expectLater(
        importFile('bad.$ext', utf8.encode('bad')),
        throwsFormatException,
      );
    }
    await expectLater(
      importFile('big.txt', Uint8List(maxFileSize + 1)),
      throwsFormatException,
    );
  });
}
