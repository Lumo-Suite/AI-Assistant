import 'dart:convert';

import 'package:flutter_appauth/flutter_appauth.dart';

const microsoftImapHost = 'outlook.office365.com';
const microsoftClientId = String.fromEnvironment('MICROSOFT_CLIENT_ID');
const microsoftRedirect = 'com.lumosuite.aiassistant:/oauth2redirect';
const microsoftAuthority =
    'https://login.microsoftonline.com/common/oauth2/v2.0';
const microsoftScopes = [
  'offline_access',
  'https://outlook.office.com/IMAP.AccessAsUser.All',
];

const microsoftEndpoints = AuthorizationServiceConfiguration(
  authorizationEndpoint: '$microsoftAuthority/authorize',
  tokenEndpoint: '$microsoftAuthority/token',
);

Future<MailGrant> authorizeMicrosoft({
  required String address,
  String? refresh,
}) async {
  if (microsoftClientId.isEmpty) {
    throw const FormatException('当前构建尚未配置 Microsoft 应用 ID');
  }
  const auth = FlutterAppAuth();
  final TokenResponse result = refresh == null
      ? await auth.authorizeAndExchangeCode(
          AuthorizationTokenRequest(
            microsoftClientId,
            microsoftRedirect,
            loginHint: address,
            scopes: microsoftScopes,
            serviceConfiguration: microsoftEndpoints,
            promptValues: const ['select_account'],
          ),
        )
      : await auth
            .token(
              TokenRequest(
                microsoftClientId,
                microsoftRedirect,
                refreshToken: refresh,
                scopes: microsoftScopes,
                serviceConfiguration: microsoftEndpoints,
              ),
            )
            .timeout(const Duration(seconds: 15));
  final access = result.accessToken, next = result.refreshToken ?? refresh;
  final expires = result.accessTokenExpirationDateTime;
  if (access == null ||
      access.isEmpty ||
      next == null ||
      next.isEmpty ||
      expires == null) {
    throw const FormatException('Microsoft 未提供完整的离线授权');
  }
  return MailGrant(access, next, expires);
}

class MailGrant {
  const MailGrant(this.access, this.refresh, this.expires);
  final String access, refresh;
  final DateTime expires;

  String encode() => jsonEncode({
    'access': access,
    'refresh': refresh,
    'expires': expires.millisecondsSinceEpoch,
  });

  factory MailGrant.decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final grant = MailGrant(
      data['access'],
      data['refresh'],
      DateTime.fromMillisecondsSinceEpoch(data['expires']),
    );
    if (grant.access.isEmpty || grant.refresh.isEmpty) {
      throw const FormatException('请重新授权 Microsoft 邮箱');
    }
    return grant;
  }

  Future<MailGrant> validAt(
    DateTime now,
    Future<MailGrant> Function(String) renew,
  ) async {
    if (expires.isAfter(now.add(const Duration(minutes: 3)))) return this;
    final next = await renew(refresh);
    if (next.access.isEmpty || !next.expires.isAfter(now)) {
      throw const FormatException('Microsoft 邮箱授权已过期');
    }
    return next.refresh.isEmpty
        ? MailGrant(next.access, refresh, next.expires)
        : next;
  }
}
