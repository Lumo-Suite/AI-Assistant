import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:http/http.dart' as http;

import 'cloud_calendar.dart';
import 'documents.dart';
import 'office_calendar.dart';
import 'response_bytes.dart';
import 'statement.dart';

const gmailReadScope = 'https://www.googleapis.com/auth/gmail.readonly';
const gmailLimit = 8 * 1024 * 1024;
typedef GmailItem = ({String id, String subject, String from, int size});

Future<GmailImport> gmailLogin() async {
  String? token;
  if (defaultTargetPlatform == TargetPlatform.android) {
    token = await officeChannel.invokeMethod<String>('gmailRead');
  } else {
    final client = await googleAppleClient();
    final grant = await const FlutterAppAuth().authorizeAndExchangeCode(
      AuthorizationTokenRequest(
        client.id,
        client.redirect,
        promptValues: const ['select_account'],
        externalUserAgent:
            ExternalUserAgent.ephemeralAsWebAuthenticationSession,
        serviceConfiguration: googleEndpoints,
        scopes: const [gmailReadScope],
      ),
    );
    token = grant.accessToken;
  }
  if (token == null || token.isEmpty) {
    throw const FormatException('未获得 Gmail 只读授权');
  }
  return GmailImport(token);
}

class GmailImport {
  GmailImport(this._token, {http.Client? client})
    : _client = client ?? http.Client();
  String _token;
  final http.Client _client;
  final _items = <String, GmailItem>{};
  bool get closed => _token.isEmpty;
  void close() {
    _token = '';
    _items.clear();
    _client.close();
  }

  void _active() {
    if (closed) throw const FormatException('请重新连接 Gmail');
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? query,
    int limit = 262144,
  }) async {
    _active();
    final uri = Uri.https(
      'gmail.googleapis.com',
      '/gmail/v1/users/me/$path',
      query,
    );
    final request = http.Request('GET', uri)..followRedirects = false;
    request.headers['Authorization'] = 'Bearer $_token';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      if ([401, 403].contains(response.statusCode)) close();
      await response.stream.listen(null).cancel();
      _active();
      throw const FormatException('Gmail 暂时无法读取，请稍后重试');
    }
    final bytes = await responseBytes(response.stream, limit);
    _active();
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  Future<String> profile() async {
    final address = (await _get(
      'profile',
      query: {'fields': 'emailAddress'},
    ))['emailAddress'];
    if (address is! String ||
        !RegExp(r'^[^@\s\x00-\x1f]+@[^@\s\x00-\x1f]+$').hasMatch(address)) {
      throw const FormatException('无法核对 Gmail 地址');
    }
    return address;
  }

  Future<List<GmailItem>> candidates() async {
    _items.clear();
    final result = await _get(
      'messages',
      query: {
        'q': 'newer_than:90d -in:sent -in:drafts subject:(账单 OR 发票 OR 还款 OR invoice OR statement OR receipt)',
        'maxResults': '10',
        'fields': 'messages(id),resultSizeEstimate',
      },
    );
    final messages = result['messages'];
    if (messages == null && result['resultSizeEstimate'] == 0) return [];
    if (messages is! List || messages.length > 10) {
      throw const FormatException('邮件列表异常');
    }
    final items = <String, GmailItem>{};
    for (final item in messages) {
      final id = item['id'];
      if (id is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id) ||
          items.containsKey(id)) {
        throw const FormatException('邮件编号异常');
      }
      final data = await _get(
        'messages/$id',
        query: {
          'format': 'metadata',
          'fields': 'id,sizeEstimate,payload(headers)',
        },
      );
      final size = data['sizeEstimate'];
      if (data['id'] != id || size is! int || size <= 0) {
        throw const FormatException('邮件编号或大小异常');
      }
      final headers = data['payload']['headers'] as List;
      String header(String name) {
        final value = headers
            .where((h) => h['name'].toString().toLowerCase() == name)
            .singleOrNull?['value'];
        if (value is! String || value.trim().isEmpty) return '未提供';
        return String.fromCharCodes(
          value
              .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), ' ')
              .runes
              .take(240),
        );
      }

      items[id] = (
        id: id,
        subject: header('subject'),
        from: header('from'),
        size: size,
      );
    }
    _active();
    _items.addAll(items);
    return items.values.toList();
  }

  Future<ImportPlan> read(Set<String> ids) async {
    _active();
    final selected = ids.toList();
    if (selected.isEmpty ||
        selected.any(
          (id) => (_items[id]?.size ?? gmailLimit + 1) > gmailLimit,
        )) {
      throw const FormatException('请重新选择邮件');
    }
    final plans = <ImportPlan>[], errors = <String>[];
    for (final id in selected) {
      final response = await _get(
        'messages/$id',
        query: {'format': 'raw', 'fields': 'id,raw'},
        limit: 12 * 1024 * 1024,
      );
      if (response['id'] != id || response['raw'] is! String) {
        throw const FormatException('邮件编号或内容异常');
      }
      final bytes = base64Url.decode(base64Url.normalize(response['raw']));
      if (bytes.isEmpty || bytes.length > gmailLimit) {
        throw const FormatException('邮件为空或超过 8 MB');
      }
      try {
        plans.add(await documentImport(bytes, 'gmail.eml'));
      } catch (_) {
        errors.add('一封 Gmail 邮件无法解析');
      }
      _active();
    }
    return ImportPlan(plans.expand((p) => p.rows).toList(), [
      ...errors,
      ...plans.expand((p) => p.skipped),
    ], plans.expand((p) => p.positions).toList());
  }
}
