import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'care.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'vault.dart';

class HealthLocks {
  HealthLocks({MemoryStore? store})
    : _store = store ?? DeviceMemoryStore(name: 'assistant.health.locks.v1');
  final MemoryStore _store;

  Future<Map<String, Memory>> read() async {
    final rows = await _store.read();
    final result = <String, Memory>{};
    for (final row in rows) {
      final name = row.title.trim();
      if (result.containsKey(name) ||
          name.isEmpty ||
          base64Decode(row.body).length != 48) {
        throw const FormatException('成员密码设置异常');
      }
      result[name] = row;
    }
    return result;
  }

  Future<void> protect(
    String name,
    String password,
    bool Function() active,
  ) async {
    name = name.trim();
    if (name.isEmpty || password.trim().length < 10) {
      throw const FormatException('请核对成员与密码');
    }
    final random = Random.secure();
    final salt = List.generate(16, (_) => random.nextInt(256));
    final verifier = await derivePasswordBytes(password, salt);
    if ((await read()).containsKey(name) || !active()) {
      throw const FormatException('请刷新后重试');
    }
    await _store.write(
      null,
      Memory(
        title: name,
        subject: Subject.family,
        allowed: false,
        date: DateTime.now(),
        body: base64Encode([...salt, ...verifier]),
      ),
    );
  }

  Future<HealthAccess> open({String? name, String? password}) async {
    final rows = await read();
    final row = rows[name];
    if (name != null) {
      if (row == null || password == null) {
        throw const FormatException('请重新选择成员');
      }
      final bytes = base64Decode(row.body);
      final actual = await derivePasswordBytes(password, bytes.sublist(0, 16));
      if (Mac(actual) != Mac(bytes.sublist(16))) {
        throw const FormatException('成员密码不正确');
      }
    }
    return HealthAccess._(this, row);
  }
}

class HealthAccess {
  HealthAccess._(this._locks, this._member);
  final HealthLocks _locks;
  final Memory? _member;
  String? get name => _member?.title;
  bool _closed = false;
  void close() => _closed = true;
  void _check() {
    if (_closed) throw const FormatException('请重新选择成员');
  }

  Future<void> removePassword() async {
    _check();
    if (_member == null) throw const FormatException('请选择已锁定的成员');
    close();
    await _locks._store.write(_member, null);
  }

  Future<bool Function(String)> _filter() async {
    _check();
    final locks = await _locks.read();
    _check();
    if (_member != null) {
      if (locks[name]?.revision != _member.revision) {
        throw const FormatException('请重新验证成员密码');
      }
      return (owner) => owner.trim() == name;
    }
    return (owner) => !locks.containsKey(owner.trim());
  }

  MemoryStore plans(MemoryStore source) =>
      _Records(this, source, (m) => Care.decode(m).owner);
  FileMemoryStore reports(FileMemoryStore source) => _Reports(this, source);
}

class _Records implements MemoryStore {
  _Records(this.access, this.source, this.owner);
  final HealthAccess access;
  final MemoryStore source;
  final String Function(Memory) owner;

  @override
  Future<List<Memory>> read() async {
    final allowed = await access._filter();
    final records = await source.read();
    access._check();
    return records.where((r) => allowed(owner(r))).toList();
  }

  Future<void> check(Memory? before, Memory? after) async {
    final allowed = await access._filter();
    if (before != null) {
      // Check the persisted owner, even if the caller supplied a stale copy.
      final records = await source.read();
      if (!records.any(
        (r) =>
            r.id == before.id &&
            r.revision == before.revision &&
            allowed(owner(r)),
      )) {
        throw const FormatException('记录已变更或成员已锁定');
      }
    }
    access._check();
    if (after != null && !allowed(owner(after))) {
      throw const FormatException('请先打开对应成员的档案');
    }
  }

  @override
  Future<void> write(Memory? before, Memory? after) async {
    await check(before, after);
    await source.write(before, after);
  }
}

class _Reports extends _Records implements FileMemoryStore {
  _Reports(HealthAccess access, FileMemoryStore source)
    : super(access, source, (m) => m.source);
  FileMemoryStore get files => source as FileMemoryStore;
  @override
  Future<Uint8List> original(Memory memory) async {
    await check(memory, null);
    final data = await files.original(memory);
    access._check();
    return data;
  }

  @override
  Future<void> attach(Memory memory, Uint8List bytes, {Memory? before}) async {
    await check(before, memory);
    await files.attach(memory, bytes, before: before);
  }
}
