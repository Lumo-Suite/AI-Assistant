import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';

import 'cloud_calendar.dart';
import 'microsoft_access.dart';
import 'office_calendar.dart';

const gmailHost = 'imap.gmail.com';
const _scopes = ['https://mail.google.com/'];
const _android = MethodChannel('assistant/gmail-background');
const androidGmailGrant = 'google-play-services';

Future<String> authorizeGmailSync(String address) async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    final token = await officeChannel.invokeMethod<String>(
      'gmailSync',
      address,
    );
    if (token == null || token.isEmpty) {
      throw const FormatException('Google 登录未完成');
    }
    return androidGmailGrant;
  }
  final client = await googleAppleClient();
  final result = await const FlutterAppAuth().authorizeAndExchangeCode(
    AuthorizationTokenRequest(
      client.id,
      client.redirect,
      loginHint: address,
      scopes: _scopes,
      serviceConfiguration: googleEndpoints,
      promptValues: const ['consent', 'select_account'],
      additionalParameters: const {'access_type': 'offline'},
    ),
  );
  return _encode(client.id, _grant(result));
}

MailGrant _grant(TokenResponse response, [String? previous]) {
  final access = response.accessToken;
  final refresh = response.refreshToken ?? previous;
  final expires = response.accessTokenExpirationDateTime;
  if (access == null ||
      access.isEmpty ||
      refresh == null ||
      refresh.isEmpty ||
      expires == null) {
    throw const FormatException('未获得 Gmail 离线授权');
  }
  return MailGrant(access, refresh, expires);
}

String _encode(String id, MailGrant grant) =>
    jsonEncode({'clientId': id, 'grant': grant.encode()});

Future<MailGrant> _refresh(String id, String refresh) async {
  final suffix = id.substring(
    0,
    id.length - '.apps.googleusercontent.com'.length,
  );
  final result = await const FlutterAppAuth().token(
    TokenRequest(
      id,
      'com.googleusercontent.apps.$suffix:/oauthredirect',
      refreshToken: refresh,
      serviceConfiguration: googleEndpoints,
    ),
  );
  return _grant(result, refresh);
}

Future<({String access, String? updated})> gmailToken(
  String address,
  String encoded, {
  required DateTime now,
  Future<MailGrant> Function(String, String) renew = _refresh,
}) async {
  if (encoded == androidGmailGrant) {
    final token = await _android.invokeMethod<String>('access', address);
    if (token == null || token.isEmpty) {
      throw const FormatException('请重新登录 Google');
    }
    return (access: token, updated: null);
  }
  final data = jsonDecode(encoded);
  final id = data['clientId'] as String;
  if (!RegExp(r'^\d+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com$')
      .hasMatch(id)) {
    throw const FormatException('Google 客户端 ID 无效');
  }
  final old = MailGrant.decode(data['grant']);
  final next = await old.validAt(now, (refresh) => renew(id, refresh));
  return (access: next.access, updated: old == next ? null : _encode(id, next));
}
