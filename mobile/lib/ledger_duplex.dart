part of 'ledger_lan.dart';

enum ExchangeResult { synced, reviewHere, reviewThere }

class LedgerReceiver {
  LedgerReceiver(this.session);
  LedgerExchange session;
  bool _closed = false;
  int rounds = 0, interruptions = 0;
  void close() {
    _closed = true;
    session.close();
  }

  Future<ExchangeResult?> listen(
    InternetAddress address,
    int port, {
    required void Function(LanTarget) ready,
    Duration duration = const Duration(hours: 8),
  }) async {
    if (port < 1024 || port > 65535) {
      throw const FormatException('端口须为 1024 至 65535');
    }
    final end = DateTime.now().add(duration);
    final deadline = Timer(duration, close);
    try {
      while (!_closed) {
        final remaining = end.difference(DateTime.now());
        if (remaining <= Duration.zero) break;
        var bound = false;
        try {
          final result = await session.start(
            listen: address,
            port: port,
            wait: remaining,
            ready: (target) {
              bound = true;
              ready(target);
            },
          );
          if (_closed) break;
          if (result != ExchangeResult.synced) return result;
          rounds++;
        } catch (e) {
          if (_closed ||
              e is TimeoutException && !DateTime.now().isBefore(end)) {
            break;
          }
          // A lost stream may be resumed from the last committed cursor.
          // Pairing, permission, binding and storage failures end the grant.
          if (!bound || e is! _Disconnected && e is! SocketException) rethrow;
          interruptions++;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (_closed) break;
        session = LedgerExchange(
          session.local,
          session.peer,
          session.book,
          autoMerge: session.autoMerge,
          verify: session.verify,
          persist: session.persist,
        );
      }
      return null;
    } finally {
      deadline.cancel();
      close();
    }
  }
}

class LedgerExchange {
  LedgerExchange(
    this.local,
    this.peer,
    this.book, {
    required this.verify,
    required this.persist,
    this.autoMerge = false,
  });
  final DeviceKey local;
  Channel peer;
  Book book;
  final Future<void> Function(Channel) verify;
  final Future<void> Function(Channel, Book?) persist;
  final bool autoMerge;
  DeltaReview? pending;
  int merged = 0;
  Socket? _socket;
  ServerSocket? _server;
  bool _closed = false;

  void close() {
    _closed = true;
    _socket?.destroy();
    _server?.close();
  }

  void _check() {
    if (_closed) throw const FormatException('已取消同步');
  }

  Future<ExchangeResult> start({
    InternetAddress? listen,
    int port = 0,
    Duration wait = const Duration(minutes: 2),
    LanTarget? connect,
    void Function(LanTarget)? ready,
  }) async {
    final address = listen ?? connect?.address;
    if (address == null ||
        (listen != null && connect != null) ||
        (!address.isLoopback && !privateIPv4(address))) {
      throw const FormatException('请选择内网地址');
    }
    try {
      _check();
      await verify(peer);
      _check();
      if (connect == null) {
        if (port != 0 && (port < 1024 || port > 65535)) {
          throw const FormatException('端口须为 1024 至 65535');
        }
        final server = await ServerSocket.bind(address, port);
        _server = server;
        _check();
        ready?.call((address: address, port: server.port));
        _socket = await server.first.timeout(wait);
      } else {
        _socket = await Socket.connect(
          address,
          connect.port,
          timeout: const Duration(seconds: 8),
        );
      }
      _check();
      // Interrupt network I/O without abandoning an in-flight database commit.
      final timer = Timer(const Duration(seconds: 90), close);
      try {
        return await _exchange(_socket!);
      } finally {
        timer.cancel();
      }
    } finally {
      close();
    }
  }

  Future<ExchangeResult> _exchange(Socket socket) async {
    final input = _Reader(socket);
    final random = Random.secure();
    final nonce = List.generate(32, (_) => random.nextInt(256));
    socket.add(nonce);
    final other = await input.read(32);
    final key = await local.derive(peer.remote, purpose: 'ledger-duplex');
    // Both endpoints authenticate the two fresh challenges, direction and
    // round before selecting a sender. Payloads retain the file delta format.
    Future<Mac> proof(bool sending, int round, List<int> status) =>
        LedgerLan._mac.calculateMac([
          ...utf8.encode(sending ? local.public : peer.remote),
          ...sending ? nonce : other,
          ...sending ? other : nonce,
          round,
          ...status,
        ], secretKey: key);
    for (var round = 0; round <= 3; round++) {
      _check();
      await verify(peer);
      _check();
      final dirty = peer.changed(book);
      final canSend = peer.canSend(local);
      final status =
          (ByteData(11)
                ..setUint64(0, peer.cursor)
                ..setUint8(8, canSend ? 1 : 0)
                ..setUint8(9, dirty ? 1 : 0)
                ..setUint8(10, pending == null ? 0 : 1))
              .buffer
              .asUint8List();
      socket.add([...status, ...(await proof(true, round, status)).bytes]);
      await socket.flush();
      final remote = await input.read(status.length);
      final tag = Mac(await input.read(32));
      if (tag != await proof(false, round, remote)) {
        throw const FormatException('请核对设备配对指纹');
      }
      _check();
      if (pending != null) return ExchangeResult.reviewHere;
      if (remote[10] == 1) return ExchangeResult.reviewThere;
      final cursor = ByteData.sublistView(remote).getUint64(0);
      final same = cursor == peer.cursor;
      final resend = peer.cursor == cursor + 1 && peer.sent != null;
      final receiveAgain =
          cursor == peer.cursor + 1 && !canSend && remote[8] == 0;
      if (same) {
        if (canSend == (remote[8] == 1)) throw const FormatException('同步方向不一致');
        if (!dirty && remote[9] == 0) {
          await verify(peer);
          _check();
          return ExchangeResult.synced;
        }
      } else if (!resend && !receiveAgain) {
        throw const FormatException('同步序号不一致，请核对设备');
      }
      if (round == 3) throw const FormatException('账本仍有变化，请重新连接');
      if (resend || same && canSend) {
        if (!resend) {
          final next = await peer.send(local, book);
          _check();
          await persist(next, null);
          peer = next;
        }
        await verify(peer);
        _check();
        final bytes = utf8.encode(peer.sent!);
        if (bytes.length > LedgerLan._limit) {
          throw const FormatException('更新超过 16 MB');
        }
        socket.add(
          (ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List(),
        );
        socket.add(bytes);
        await socket.flush();
      } else {
        final size = ByteData.sublistView(await input.read(4)).getUint32(0);
        if (size == 0 || size > LedgerLan._limit) {
          throw const FormatException('更新长度无效');
        }
        final review = await peer.receive(local, book, await input.read(size));
        await verify(peer);
        _check();
        if (review.requiresReview || !autoMerge && review.rows.isNotEmpty) {
          pending = review;
          continue;
        }
        final result = review.rows.isEmpty
            ? null
            : review.merge({for (final row in review.rows) row.name: true});
        await persist(review.next, result);
        peer = review.next;
        if (result != null) {
          book = result;
          merged += review.rows.length;
        }
      }
    }
    throw const FormatException('同步未完成');
  }
}
