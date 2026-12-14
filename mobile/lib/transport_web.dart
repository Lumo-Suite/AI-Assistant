import 'pairing.dart';

class Transport {
  Transport(Pairing pair);
  void close() {}
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) =>
      throw UnsupportedError('请在原生应用中配对');
}
