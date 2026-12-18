import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'pairing.dart';

class Transport implements RemoteClient {
  Transport(this.pair) {
    _client.findProxy = (_) => 'DIRECT';
    _client.connectionTimeout = const Duration(seconds: 6);
    _client.badCertificateCallback = (cert, host, port) =>
        'https://$host:$port' == pair.origin &&
        sha256.convert(cert.der).toString() == pair.fingerprint;
  }
  final Pairing pair;
  // Empty trust store. Only the exact certificate from this QR may connect.
  final _client = HttpClient(context: SecurityContext(withTrustedRoots: false));
  String? _session;
  @override
  void close() => _client.close(force: true);
  @override
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final request = await _client.postUrl(Uri.parse('${pair.origin}/$path'));
    request.followRedirects = false;
    request.headers.set('Origin', pair.origin);
    request.headers.set('Content-Type', 'application/json');
    if (_session != null) {
      request.headers.set('Authorization', 'Bearer $_session');
    }
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final data = jsonDecode(
      await utf8.decoder.bind(response).join(),
    ) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      throw RemoteError(data['error'] ?? '请求失败', response.statusCode == 403);
    }
    if (path == 'pair') _session = data['session'] as String;
    return data;
  }
}
