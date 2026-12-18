class Pairing {
  Pairing._(this.origin, this.code, this.fingerprint);
  final String origin, code, fingerprint;
  factory Pairing.parse(String input) {
    const invalid = FormatException('请扫描桌面端的有效配对码');
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.userInfo.isNotEmpty ||
        uri.path != '/' ||
        uri.hasQuery) {
      throw invalid;
    }
    final ip = uri.host.split('.').map(int.tryParse).toList();
    if (ip.length != 4 ||
        ip.any((i) => i == null || i < 0 || i > 255) ||
        ip.join('.') != uri.host) {
      throw invalid;
    }
    final a = ip[0]!, b = ip[1]!;
    if (!(a == 10 ||
        a == 192 && b == 168 ||
        a == 172 && b >= 16 && b <= 31 ||
        a == 100 && b >= 64 && b <= 127)) {
      throw invalid;
    }
    final m = RegExp(r'^([a-zA-Z0-9_-]{32})\.([a-fA-F0-9]{64})$')
        .firstMatch(uri.fragment);
    if (m == null) throw invalid;
    return Pairing._(uri.origin, m[1]!, m[2]!.toLowerCase());
  }
}

class RemoteError implements Exception {
  RemoteError(this.message, this.expired);
  final String message;
  final bool expired;
}

abstract interface class RemoteClient {
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body);
  void close();
}
