import 'dart:async';
import 'dart:typed_data';

Future<Uint8List> responseBytes(Stream<List<int>> stream, int limit) async {
  final bytes = BytesBuilder(copy: false);
  final done = Completer<void>();
  final subscription = stream.listen(
    (part) {
      if (done.isCompleted) return;
      if (bytes.length + part.length > limit) {
        done.completeError(const FormatException('响应数据过大'));
      } else {
        bytes.add(part);
      }
    },
    onError: (Object error) {
      if (!done.isCompleted) done.completeError(error);
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  try {
    await done.future.timeout(const Duration(seconds: 12));
  } catch (_) {
    await subscription.cancel().timeout(const Duration(seconds: 2));
    rethrow;
  }
  return bytes.takeBytes();
}
