import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'agenda.dart';
import 'actions.dart' show isoDay;
import 'family_share.dart';
import 'ledger_data.dart';
import 'ledger_delta.dart';
import 'vault.dart';
import 'workflows.dart';

const ledgerKey = 'personal.ledger.v1';
const meetingDraftKey = 'meetings.draft.v1';
SharedPreferencesAsync Function() personalPreferences =
    SharedPreferencesAsync.new;

typedef Summary = ({int records, int balance, int positions});
typedef SavedVersion = ({int id, DateTime stamp, String action});
typedef RestoreEvent = ({DateTime stamp, int previous, int source, int result});
typedef LedgerSchedule = ({
  int id,
  String remote,
  String endpoint,
  String status,
  DateTime stamp,
});

class RestorePlan {
  const RestorePlan._(
    this.slot,
    this.head,
    this.source,
    this.current,
    this.target,
    this._before,
    this._value,
  );
  final String slot, _before, _value;
  final int head, source;
  final Summary current, target;
}

Summary? summaryFor(String key, String text) {
  if (key == ledgerKey) {
    if (text.startsWith(Vault.prefix)) {
      if (base64Decode(text.substring(Vault.prefix.length)).length < 45) {
        throw const FormatException('账本不完整');
      }
      return null;
    }
    final b = Book.decode(text);
    return (
      records: b.items.length,
      balance: b.netWorth,
      positions: b.positions.length,
    );
  }
  final decoded = jsonDecode(text);
  if (key == meetingDraftKey) {
    if (decoded is! Map ||
        decoded['text'] is! String ||
        decoded['date'] is! String) {
      throw const FormatException('会议草稿格式无效');
    }
    final date = DateTime.tryParse(decoded['date']);
    if (date == null || isoDay(date) != decoded['date']) {
      throw const FormatException('会议日期无效');
    }
    return (records: 1, balance: 0, positions: 0);
  }
  final entries = decoded is List ? decoded : decoded['entries'] as List;
  if (decoded is! List) {
    if (decoded['workflows'] is! Map<String, dynamic>) {
      throw const FormatException('自动化配置无效');
    }
    Workflows.decode(decoded['workflows']);
  }
  final ids = <String>{};
  for (final data in entries) {
    final item = Entry.fromJson(data);
    if (data['id'] == null || item.id.isEmpty || !ids.add(item.id)) {
      throw const FormatException('日程编号异常');
    }
  }
  return (records: entries.length, balance: 0, positions: 0);
}

class PersonalStorage extends SharedPreferencesAsync {
  PersonalStorage({
    this.name = 'assistant.personal.v1',
    this.beforeCommit,
    this.beforeKeyRemoval,
    this.afterKeyRemoval,
    this.legacyPrefix = '',
  });
  final String legacyPrefix;
  final String name;
  final Future<void> Function()? beforeCommit;
  final Future<void> Function()? beforeKeyRemoval, afterKeyRemoval;
  static const secure = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static final _cipher = AesGcm.with256bits();
  static Future<void> _commitKeys() async {
    if (Platform.isAndroid &&
        await const MethodChannel('assistant/storage_commit')
                .invokeMethod<bool>('flush') !=
            true) {
      throw const FormatException('密钥未能写入设备，请检查可用空间后重试');
    }
  }

  final _seen = <String, int>{};
  static const _managed = {ledgerKey, Agenda.key, meetingDraftKey};
  Future<Database> open() async => openDatabase(
    '${await getDatabasesPath()}/$name.db',
    version: 1,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE versions(id INTEGER PRIMARY KEY AUTOINCREMENT, slot TEXT NOT NULL, stamp INTEGER NOT NULL, action TEXT NOT NULL)',
      );
      await db.execute('CREATE INDEX by_slot ON versions(slot,id)');
      await db.execute(
        'CREATE TABLE chunks(version INTEGER NOT NULL, part INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY(version,part))',
      );
    },
  );
  Future<String> _activeName(Transaction tx) async {
    await tx.execute(
      'CREATE TABLE IF NOT EXISTS key_state(id INTEGER PRIMARY KEY, generation INTEGER NOT NULL, stamp INTEGER NOT NULL)',
    );
    final rows = await tx.query('key_state', where: 'id=1');
    return rows.isEmpty ? name : '$name.key.${rows.single['generation']}';
  }

  Future<SecretKey> _key(Transaction tx) async {
    final active = await _activeName(tx);
    final stored = await secure.read(key: active);
    if (stored != null) {
      // An unsuccessful first commit can leave a value in Android's memory cache.
      if (Platform.isAndroid &&
          (await tx.query('versions', limit: 1)).isEmpty) {
        await _commitKeys();
      }
      return SecretKey(base64Decode(stored));
    }
    if ((await tx.query('versions', limit: 1)).isNotEmpty) {
      throw const FormatException('无法取得本机数据密钥');
    }
    final key = await _cipher.newSecretKey();
    await secure.write(
      key: active,
      value: base64Encode(await key.extractBytes()),
    );
    await _commitKeys();
    return key;
  }

  // Commit the retirement request with the data. Secure storage cannot
  // participate in the SQLite transaction.
  Future<bool> rotateKey() async {
    final db = await open();
    await db.transaction((tx) async {
      final old = await _key(tx);
      final generation =
          (Sqflite.firstIntValue(
                await tx.rawQuery(
                  'SELECT generation FROM key_state WHERE id=1',
                ),
              ) ??
              0) +
          1;
      final target = '$name.key.$generation';
      final fresh = await _cipher.newSecretKey();
      final encoded = base64Encode(await fresh.extractBytes());
      await secure.write(key: target, value: encoded);
      await _commitKeys();
      if (await secure.read(key: target) != encoded) {
        throw const FormatException('新密钥校验失败');
      }
      final rows = await tx.query('versions', columns: ['id', 'slot']);
      for (final row in rows) {
        final id = row['id'] as int;
        final slot = row['slot'] as String;
        final clear = await _read(tx, slot, id, old);
        await tx.delete('chunks', where: 'version=?', whereArgs: [id]);
        await _writeChunks(tx, slot, id, clear, fresh);
        if (await _read(tx, slot, id, fresh) != clear) {
          throw const FormatException('重新加密校验失败');
        }
      }
      await tx.insert('key_state', {
        'id': 1,
        'generation': generation,
        'stamp': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.execute(
        'CREATE TABLE IF NOT EXISTS key_retirements(generation INTEGER PRIMARY KEY)',
      );
      await tx.insert('key_retirements', {'generation': generation - 1});
      await beforeCommit?.call();
    });
    return retryKeyCleanup();
  }

  Future<bool> retryKeyCleanup() async {
    try {
      final db = await open();
      return await db.transaction((tx) async {
        final exists = await tx.rawQuery(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='key_retirements'",
        );
        if (exists.isEmpty) return true;
        final retired = await tx.query('key_retirements');
        if (retired.isEmpty) return true;
        final current = Sqflite.firstIntValue(
          await tx.rawQuery('SELECT generation FROM key_state WHERE id=1'),
        );
        if (current == null || current < 1) return false;
        final generations = retired
            .map((row) => row['generation'] as int)
            .toList();
        if (generations.any((g) => g < 0 || g >= current)) return false;
        final encoded = await secure.read(key: '$name.key.$current');
        if (encoded == null) return false;
        final active = SecretKey(base64Decode(encoded));
        final versions = await tx.query('versions', columns: ['id', 'slot']);
        for (final row in versions) {
          await _read(tx, row['slot'] as String, row['id'] as int, active);
        }
        await beforeKeyRemoval?.call();
        for (final generation in generations) {
          final key = generation == 0 ? name : '$name.key.$generation';
          if (await secure.containsKey(key: key)) {
            await secure.delete(key: key);
          }
          if (await secure.read(key: key) != null) return false;
        }
        await _commitKeys();
        await afterKeyRemoval?.call();
        await tx.delete('key_retirements');
        return true;
      });
    } catch (_) {
      return false;
    }
  }

  Future<DateTime?> lastRotation() async {
    final db = await open();
    return db.transaction((tx) async {
      await _activeName(tx);
      final stamp = Sqflite.firstIntValue(
        await tx.rawQuery('SELECT stamp FROM key_state WHERE id=1'),
      );
      return stamp == null ? null : DateTime.fromMillisecondsSinceEpoch(stamp);
    });
  }

  Future<int> _head(Transaction tx, String slot) async =>
      Sqflite.firstIntValue(
        await tx.rawQuery('SELECT MAX(id) FROM versions WHERE slot=?', [slot]),
      ) ??
      0;
  Future<String> _read(
    Transaction tx,
    String slot,
    int id,
    SecretKey key,
  ) async {
    final parts = await tx.query(
      'chunks',
      where: 'version=?',
      whereArgs: [id],
      orderBy: 'part',
    );
    final bytes = BytesBuilder(copy: false);
    for (final row in parts) {
      bytes.add(row['data'] as Uint8List);
    }
    final clear = await _cipher.decrypt(
      SecretBox.fromConcatenation(
        bytes.takeBytes(),
        nonceLength: 12,
        macLength: 16,
      ),
      secretKey: key,
      aad: utf8.encode('$slot:$id'),
    );
    return utf8.decode(clear);
  }

  Future<int> _append(
    Transaction tx,
    String slot,
    String raw,
    String action,
    SecretKey key, {
    DateTime? stamp,
  }) async {
    final before = _managed.contains(slot) ? summaryFor(slot, raw) : null;
    final id = await tx.insert('versions', {
      'slot': slot,
      'stamp': (stamp ?? DateTime.now()).millisecondsSinceEpoch,
      'action': action,
    });
    await _writeChunks(tx, slot, id, raw, key);
    final copy = await _read(tx, slot, id, key);
    if (copy != raw ||
        _managed.contains(slot) && summaryFor(slot, copy) != before) {
      throw const FormatException('记录数或余额校验失败');
    }
    return id;
  }

  Future<void> _writeChunks(
    Transaction tx,
    String slot,
    int id,
    String raw,
    SecretKey key,
  ) async {
    final box = await _cipher.encrypt(
      utf8.encode(raw),
      secretKey: key,
      aad: utf8.encode('$slot:$id'),
    );
    final bytes = box.concatenation();
    const length = 256 * 1024;
    for (var i = 0; i < bytes.length; i += length) {
      await tx.insert('chunks', {
        'version': id,
        'part': i ~/ length,
        'data': Uint8List.fromList(
          bytes.sublist(i, (i + length).clamp(0, bytes.length)),
        ),
      });
    }
  }

  Future<void> _trim(Transaction tx, String slot, int keep) async {
    const old =
        'SELECT id FROM versions WHERE slot=? ORDER BY id DESC LIMIT -1 OFFSET ?';
    await tx.rawDelete('DELETE FROM chunks WHERE version IN ($old)', [
      slot,
      keep,
    ]);
    await tx.rawDelete('DELETE FROM versions WHERE id IN ($old)', [slot, keep]);
  }

  @override
  Future<String?> getString(String key) async {
    if (!_managed.contains(key)) return super.getString(key);
    final legacyKey = '$legacyPrefix$key';
    final legacy = await super.getString(legacyKey);
    final db = await open();
    final (id, raw) = await db.transaction((tx) async {
      var id = await _head(tx, key);
      if (id == 0 && legacy == null) return (0, null as String?);
      final secret = await _key(tx);
      if (id == 0) {
        await _append(tx, key, legacy!, 'backup', secret);
        id = await _append(tx, key, legacy, 'migration', secret);
        await beforeCommit?.call();
        if (await super.getString(legacyKey) != legacy) {
          throw const FormatException('迁移期间旧数据已变化，请重新读取');
        }
      }
      return (id, await _read(tx, key, id, secret));
    });
    // Retire only a byte-identical legacy copy after the SQLite commit.
    if (legacy != null &&
        legacy == raw &&
        await super.getString(legacyKey) == legacy) {
      await super.remove(legacyKey);
    }
    _seen[key] = id;
    return raw;
  }

  @override
  Future<void> remove(String key) async {
    if (key != meetingDraftKey) return super.remove(key);
    final db = await open();
    await db.transaction((tx) async {
      if (await _head(tx, key) != _seen[key] ||
          await super.getString('$legacyPrefix$key') != null) {
        throw const FormatException('草稿已变化，请重新打开');
      }
      await _trim(tx, key, 0);
      await beforeCommit?.call();
    });
    _seen[key] = 0;
  }

  @override
  Future<void> setString(String key, String value) async {
    if (!_managed.contains(key)) return super.setString(key, value);
    if (!_seen.containsKey(key)) throw StateError('写入前请先读取');
    final db = await open();
    final head = await db.transaction((tx) async {
      final id = await _head(tx, key);
      if (id != _seen[key]) throw const FormatException('数据已变化，请重新打开');
      if (key == meetingDraftKey &&
          await super.getString('$legacyPrefix$key') != null) {
        throw const FormatException('旧草稿尚未完成迁移');
      }
      final secret = await _key(tx);
      final locked = key == ledgerKey && value.startsWith(Vault.prefix);
      final wasLocked =
          key == ledgerKey &&
          id != 0 &&
          (await _read(tx, key, id, secret)).startsWith(Vault.prefix);
      if (wasLocked && !locked) throw const FormatException('不能覆盖受保护账本');
      if (locked &&
          !wasLocked &&
          await super.getString('$legacyPrefix$key') != null) {
        throw const FormatException('旧账本尚未完成迁移');
      }
      final next = await _append(
        tx,
        key,
        value,
        locked && !wasLocked ? 'lock' : 'save',
        secret,
      );
      await _trim(
        tx,
        key,
        key == meetingDraftKey || locked && !wasLocked ? 1 : 7,
      );
      await beforeCommit?.call();
      return next;
    });
    _seen[key] = head;
  }

  Future<List<SavedVersion>> versions(String slot) async {
    final rows = await (await open()).query(
      'versions',
      where: 'slot=?',
      whereArgs: [slot],
      orderBy: 'id DESC',
    );
    return [
      for (final r in rows)
        (
          id: r['id'] as int,
          stamp: DateTime.fromMillisecondsSinceEpoch(r['stamp'] as int),
          action: r['action'] as String,
        ),
    ];
  }

  Future<RestorePlan> preview(String slot, int id, {Vault? vault}) async {
    final db = await open();
    return db.transaction((tx) async {
      final head = await _head(tx, slot);
      if (head != _seen[slot] || id >= head || !_managed.contains(slot)) {
        throw const FormatException('数据已变化，请重新打开');
      }
      final key = await _key(tx);
      final current = await _read(tx, slot, head, key);
      final source = await _read(tx, slot, id, key);
      Future<Summary> stats(String raw) async {
        if (slot == ledgerKey && raw.startsWith(Vault.prefix)) {
          if (vault == null) throw const FormatException('请先解锁账本');
          final book = await vault.readVersion(raw);
          return (
            records: book.items.length,
            balance: book.netWorth,
            positions: book.positions.length,
          );
        }
        return summaryFor(slot, raw)!;
      }

      if (slot == ledgerKey &&
          current.startsWith(Vault.prefix) != source.startsWith(Vault.prefix)) {
        throw const FormatException('账本保护状态不一致');
      }
      return RestorePlan._(
        slot,
        head,
        id,
        await stats(current),
        await stats(source),
        current,
        source,
      );
    });
  }

  Future<DeviceKey> identity() async {
    final db = await open();
    return db.transaction((tx) async {
      final key = '$name.device';
      final seed = await secure.read(key: key);
      if (seed != null) return DeviceKey.create(base64Decode(seed));
      final device = await DeviceKey.create();
      await secure.write(key: key, value: base64Encode(await device.seed()));
      await _commitKeys();
      return device;
    });
  }

  Future<List<Channel>> peers() async {
    final db = await open();
    return db.transaction((tx) async {
      final rows = await tx.rawQuery(
        "SELECT * FROM versions WHERE slot LIKE 'peer:%' AND action != 'revoke'",
      );
      final peers = <Channel>[];
      for (final row in rows) {
        final raw = await _read(
          tx,
          row['slot'] as String,
          row['id'] as int,
          await _key(tx),
        );
        peers.add(Channel.decode(jsonDecode(raw)));
      }
      return peers;
    });
  }

  static const _schedule = 'automatic.ledger.v1';

  Future<LedgerSchedule?> ledgerSchedule() async =>
      (await open()).transaction((tx) async {
        final id = await _head(tx, _schedule);
        if (id == 0) return null;
        final raw = await _read(tx, _schedule, id, await _key(tx));
        if (raw == 'off') return null;
        final data = jsonDecode(raw);
        return (
          id: id,
          remote: data['remote'] as String,
          endpoint: data['endpoint'] as String,
          status: data['status'] as String,
          stamp: DateTime.parse(data['stamp']),
        );
      });

  Future<void> _checkSchedule(Transaction tx, String remote, int? id) async {
    if (id == null) return;
    if (id != await _head(tx, _schedule)) {
      throw const FormatException('后台授权已更新');
    }
    final raw = await _read(tx, _schedule, id, await _key(tx));
    if (raw == 'off' || jsonDecode(raw)['remote'] != remote) {
      throw const FormatException('后台授权已关闭');
    }
  }

  Future<void> setLedgerSchedule(
    String remote,
    String? endpoint, {
    int? expected,
    String status = '等待同步',
  }) async {
    await (await open()).transaction((tx) async {
      // Stopping the same device remains valid after a worker status update.
      final revision = endpoint == null ? await _head(tx, _schedule) : expected;
      if (revision == 0) return;
      await _checkSchedule(tx, remote, revision);
      final key = await _key(tx);
      if (endpoint != null) {
        final slot = 'peer:$remote';
        final id = await _head(tx, slot);
        if (id == 0 || await _read(tx, slot, id, key) == 'revoked') {
          throw const FormatException('请先配对设备');
        }
        if (expected == null) {
          final current = await _head(tx, _schedule);
          if (current != 0 &&
              await _read(tx, _schedule, current, key) != 'off') {
            throw const FormatException('请先关闭原后台授权');
          }
          final head = await _head(tx, ledgerKey);
          if (head != 0 &&
              (await _read(
                tx,
                ledgerKey,
                head,
                key,
              )).startsWith(Vault.prefix)) {
            throw const FormatException('密码账本仅支持手动同步');
          }
        }
      }
      await _append(
        tx,
        _schedule,
        endpoint == null
            ? 'off'
            : jsonEncode({
                'remote': remote,
                'endpoint': endpoint,
                'status': status,
                'stamp': DateTime.now().toUtc().toIso8601String(),
              }),
        'schedule',
        key,
      );
      await _trim(tx, _schedule, 1);
    });
  }

  Future<void> verifyPeer(
    Channel peer, {
    bool checkLedger = false,
    int? scheduleId,
  }) async {
    final slot = 'peer:${peer.remote}';
    await (await open()).transaction((tx) async {
      await _checkSchedule(tx, peer.remote, scheduleId);
      final id = await _head(tx, slot);
      if (id == 0) throw const FormatException('设备尚未配对');
      final raw = await _read(tx, slot, id, await _key(tx));
      if (raw == 'revoked') throw const FormatException('此设备已撤权');
      if (raw != jsonEncode(peer)) throw const FormatException('设备进度已更新，请刷新');
      if (checkLedger && await _head(tx, ledgerKey) != _seen[ledgerKey]) {
        throw const FormatException('账本已更新，请重新打开');
      }
    });
  }

  Future<void> exchange(
    Channel next, {
    bool revoke = false,
    String? ledger,
    int? scheduleId,
  }) async {
    final slot = 'peer:${next.remote}';
    final db = await open();
    final updated = await db.transaction((tx) async {
      await _checkSchedule(tx, next.remote, scheduleId);
      final key = await _key(tx);
      final prior = await _head(tx, slot);
      if (prior == 0) {
        if (next.cursor != 0 || revoke || ledger != null) {
          throw const FormatException('设备尚未配对');
        }
      } else {
        final raw = await _read(tx, slot, prior, key);
        if (raw == 'revoked') throw const FormatException('此设备已撤权');
        final current = Channel.decode(jsonDecode(raw));
        if (!revoke && next.cursor != current.cursor + 1) {
          throw const FormatException('设备进度已更新，请刷新');
        }
      }
      int? revision;
      if (!revoke) {
        final id = await _head(tx, ledgerKey);
        if (id != _seen[ledgerKey]) throw const FormatException('账本已更新，请重新打开');
        if (ledger != null) {
          if (next.sent != null) throw const FormatException('同步方向错误');
          if (id != 0 &&
              (await _read(tx, ledgerKey, id, key)).startsWith(Vault.prefix) !=
                  ledger.startsWith(Vault.prefix)) {
            throw const FormatException('账本保护状态不一致');
          }
          revision = await _append(tx, ledgerKey, ledger, 'sync', key);
          await _trim(tx, ledgerKey, 7);
        }
      }
      await _append(
        tx,
        slot,
        revoke ? 'revoked' : jsonEncode(next),
        revoke ? 'revoke' : 'peer',
        key,
      );
      await _trim(tx, slot, 1);
      if (revoke) {
        final id = await _head(tx, _schedule);
        if (id != 0) {
          final raw = await _read(tx, _schedule, id, key);
          if (raw != 'off' && jsonDecode(raw)['remote'] == next.remote) {
            await _append(tx, _schedule, 'off', 'schedule', key);
            await _trim(tx, _schedule, 1);
          }
        }
      }
      await beforeCommit?.call();
      return revision;
    });
    if (updated != null) _seen[ledgerKey] = updated;
  }

  Future<List<FamilyGrant>> grants(String month) async {
    final db = await open();
    return db.transaction((tx) async {
      final rows = await tx.query(
        'versions',
        where: 'slot LIKE ? AND action=?',
        whereArgs: ['family:$month:%', 'grant'],
      );
      final grants = <FamilyGrant>[];
      for (final row in rows) {
        final value = await _read(
          tx,
          row['slot'] as String,
          row['id'] as int,
          await _key(tx),
        );
        grants.add(FamilyGrant.decode(jsonDecode(value)));
      }
      return grants;
    });
  }

  // Compare the grant and ledger heads again after the owner reviews the proposal.
  Future<void> changeGrant(
    FamilyGrant? previous, {
    FamilyGrant? next,
    String? ledger,
  }) async {
    final slot = (previous ?? next!).slot;
    if (next != null && next.slot != slot ||
        ledger != null &&
            (previous == null ||
                next != null ||
                previous.role == FamilyRole.reader)) {
      throw const FormatException('授权操作无效');
    }
    final db = await open();
    final updated = await db.transaction((tx) async {
      final secret = await _key(tx);
      final head = await _head(tx, slot);
      final current = head == 0 ? null : await _read(tx, slot, head, secret);
      if ((current == 'revoked' ? null : current) !=
          (previous == null ? null : jsonEncode(previous))) {
        throw const FormatException('授权已变更或已使用');
      }
      final id = await _head(tx, ledgerKey);
      if ((next != null || ledger != null) && id != _seen[ledgerKey]) {
        throw const FormatException('账本已更新，请重新打开');
      }
      int? revision;
      if (ledger != null) {
        if (id == 0 ||
            (await _read(tx, ledgerKey, id, secret)).startsWith(Vault.prefix) !=
                ledger.startsWith(Vault.prefix)) {
          throw const FormatException('账本保护状态不一致');
        }
        revision = await _append(tx, ledgerKey, ledger, 'family', secret);
        await _trim(tx, ledgerKey, 7);
      }
      await _append(
        tx,
        slot,
        next == null ? 'revoked' : jsonEncode(next),
        next == null ? 'revoke' : 'grant',
        secret,
      );
      await _trim(tx, slot, 1);
      await beforeCommit?.call();
      return revision;
    });
    if (updated != null) _seen[ledgerKey] = updated;
  }

  Future<List<RestoreEvent>> restoreHistory(String slot) async {
    if (slot != ledgerKey && slot != Agenda.key) {
      throw const FormatException('不支持该记录类型');
    }
    final db = await open();
    return db.transaction((tx) async {
      final audit = 'restore-log:$slot';
      final entries = await tx.query(
        'versions',
        columns: ['id'],
        where: 'slot=?',
        whereArgs: [audit],
        orderBy: 'id DESC',
        limit: 100,
      );
      if (entries.isEmpty) return <RestoreEvent>[];
      final key = await _key(tx);
      final result = <RestoreEvent>[];
      for (final entry in entries) {
        final raw = await _read(tx, audit, entry['id'] as int, key);
        final data = jsonDecode(raw) as Map<String, dynamic>;
        result.add((
          stamp: DateTime.fromMillisecondsSinceEpoch(data['stamp'] as int),
          previous: data['previous'] as int,
          source: data['source'] as int,
          result: data['result'] as int,
        ));
      }
      return result;
    });
  }

  Future<void> restore(RestorePlan plan) async {
    final db = await open();
    _seen[plan.slot] = await db.transaction((tx) async {
      if (await _head(tx, plan.slot) != plan.head ||
          _seen[plan.slot] != plan.head) {
        throw const FormatException('预览已过期，请重新核对');
      }
      final key = await _key(tx);
      if (await _read(tx, plan.slot, plan.head, key) != plan._before) {
        throw const FormatException('当前数据已变化，请重新核对');
      }
      final value = await _read(tx, plan.slot, plan.source, key);
      if (value != plan._value) throw const FormatException('所选版本已变化');
      final stamp = DateTime.now();
      final next = await _append(
        tx,
        plan.slot,
        value,
        'restore:${plan.source}',
        key,
        stamp: stamp,
      );
      if (plan.slot == ledgerKey || plan.slot == Agenda.key) {
        final audit = 'restore-log:${plan.slot}';
        await _append(
          tx,
          audit,
          jsonEncode({
            'stamp': stamp.millisecondsSinceEpoch,
            'previous': plan.head,
            'source': plan.source,
            'result': next,
          }),
          'restore-log',
          key,
          stamp: stamp,
        );
        await _trim(tx, audit, 100);
      }
      await _trim(tx, plan.slot, 7);
      await beforeCommit?.call();
      return next;
    });
  }
}
