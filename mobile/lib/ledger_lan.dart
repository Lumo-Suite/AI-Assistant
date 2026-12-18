import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'ledger_delta.dart';
import 'ledger_data.dart';

part 'ledger_duplex.dart';

bool privateIPv4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final ip = address.rawAddress;
  return ip[0] == 10 ||
      ip[0] == 192 && ip[1] == 168 ||
      ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31;
}

Future<List<InternetAddress>> lanAddresses() async => [
  for (final network in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  ))
    for (final address in network.addresses)
      if (privateIPv4(address)) address,
];

typedef LanTarget = ({InternetAddress address, int port});

LanTarget lanTarget(String value) {
  final parts = value.trim().split(':');
  final address = InternetAddress.tryParse(parts.first);
  final port = parts.length == 2 ? int.tryParse(parts.last) : null;
  if (address == null ||
      !privateIPv4(address) ||
      address.address != parts.first ||
      port == null ||
      port < 1024 ||
      port > 65535 ||
      port.toString() != parts.last) {
    throw const FormatException('请核对局域网地址和端口');
  }
  return (address: address, port: port);
}

class _Disconnected extends FormatException {
  const _Disconnected() : super('传输中断，请重试');
}

// Multiple frames can arrive in one TCP chunk, or one frame across many.
class _Reader {
  _Reader(Socket socket) : chunks = StreamIterator(socket);
  final StreamIterator<Uint8List> chunks;
  Uint8List remaining = Uint8List(0);
  Future<Uint8List> read(int count) async {
    final result = Uint8List(count);
    var offset = 0;
    while (offset < count) {
      if (remaining.isEmpty) {
        if (!await chunks.moveNext()) throw const _Disconnected();
        remaining = chunks.current;
      }
      final n = min(count - offset, remaining.length);
      result.setRange(offset, offset + n, remaining);
      remaining = Uint8List.sublistView(remaining, n);
      offset += n;
    }
    return result;
  }
}

class LedgerLan {
  LedgerLan(this.local, this.peer);
  final DeviceKey local;
  final Channel peer;
  static const _limit = 16 * 1024 * 1024;
  static final _mac = Hmac.sha256();
  ServerSocket? _server;
  Socket? _socket;
  bool _closed = false;
  void close() {
    _closed = true;
    _socket?.destroy();
    _server?.close();
  }

  void _check() {
    if (_closed) throw const FormatException('已取消传输');
  }

  Future<SecretKey> _key(String sender, int cursor) =>
      local.derive(peer.remote, purpose: 'ledger-lan.$sender.$cursor');

  Future<void> offer(
    InternetAddress address, {
    required void Function(LanTarget) ready,
    required Future<Channel> Function() prepare,
  }) async {
    if (!privateIPv4(address) && !address.isLoopback) {
      throw const FormatException('请选择内网地址');
    }
    final server = await ServerSocket.bind(address, 0);
    _server = server;
    try {
      _check();
      ready((address: address, port: server.port));
      final socket = await server.first.timeout(const Duration(minutes: 2));
      _socket = socket;
      _check();
      await _send(socket, prepare).timeout(const Duration(seconds: 60));
    } finally {
      close();
    }
  }

  Future<void> _send(Socket socket, Future<Channel> Function() prepare) async {
    final cursor = peer.sent == null ? peer.cursor + 1 : peer.cursor;
    final key = await _key(local.public, cursor);
    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final reader = _Reader(socket);
    socket.add(nonce);
    final proof = await reader.read(32);
    if (Mac(proof) != await _mac.calculateMac([0, ...nonce], secretKey: key)) {
      throw const FormatException('设备指纹或同步序号不匹配');
    }
    _check();
    final channel = await prepare();
    _check();
    if (channel.remote != peer.remote ||
        channel.cursor != cursor ||
        channel.sent == null) {
      throw const FormatException('同步进度已变化');
    }
    final bytes = utf8.encode(channel.sent!);
    if (bytes.length > _limit) throw const FormatException('更新超过 16 MB');
    socket.add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
    socket.add(bytes);
    await socket.flush();
    final ack = await reader.read(32);
    if (Mac(ack) != await _mac.calculateMac([1, ...nonce], secretKey: key)) {
      throw const FormatException('接收确认无效，请重发');
    }
  }

  Future<DeltaReview> fetch(
    LanTarget target,
    Future<DeltaReview> Function(Uint8List) review,
  ) async {
    if (!privateIPv4(target.address) && !target.address.isLoopback) {
      throw const FormatException('仅支持局域网地址');
    }
    try {
      _check();
      final socket = await Socket.connect(
        target.address,
        target.port,
        timeout: const Duration(seconds: 8),
      );
      _socket = socket;
      _check();
      return await _receive(
        socket,
        review,
      ).timeout(const Duration(seconds: 60));
    } finally {
      close();
    }
  }

  Future<DeltaReview> _receive(
    Socket socket,
    Future<DeltaReview> Function(Uint8List) review,
  ) async {
    final key = await _key(peer.remote, peer.cursor + 1);
    final reader = _Reader(socket);
    final nonce = await reader.read(32);
    socket.add((await _mac.calculateMac([0, ...nonce], secretKey: key)).bytes);
    final length = ByteData.sublistView(await reader.read(4)).getUint32(0);
    if (length == 0 || length > _limit) throw const FormatException('更新长度无效');
    final bytes = await reader.read(length);
    _check();
    final result = await review(bytes);
    _check();
    socket.add((await _mac.calculateMac([1, ...nonce], secretKey: key)).bytes);
    await socket.flush();
    return result;
  }
}
