import 'pairing.dart';

class Transport implements RemoteClient {
  Transport(Pairing pair);
  @override
  void close() {}
  @override
  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) =>
      throw UnsupportedError('请在原生应用中配对');
}
