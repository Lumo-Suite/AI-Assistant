import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import 'knowledge.dart';
import 'notion_source.dart';

abstract interface class MemoryStore {
  Future<List<Memory>> read();
  Future<void> write(Memory? before, Memory? after);
}

abstract interface class FileMemoryStore implements MemoryStore {
  Future<void> attach(Memory memory, Uint8List bytes, {Memory? before});
  Future<Uint8List> original(Memory memory);
}

class DeviceMemoryStore implements FileMemoryStore {
  DeviceMemoryStore({this.name = 'assistant.knowledge.v1'})
    : _secure = _unlocked;
  DeviceMemoryStore.publicSources({String suffix = ''})
    : name = 'assistant.public.sources.v1$suffix',
      _secure = const FlutterSecureStorage(
        iOptions: IOSOptions(
          accessibility: KeychainAccessibility.first_unlock_this_device,
        ),
      );
  final String name;
  final FlutterSecureStorage _secure;
  static const _unlocked = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static final _cipher = AesGcm.with256bits();
  static Future<void> _files(Database db) => db.execute(
    'CREATE TABLE originals (id TEXT PRIMARY KEY, tag BLOB NOT NULL UNIQUE, payload BLOB NOT NULL)',
  );
  Future<Database> _open() async => openDatabase(
    '${await getDatabasesPath()}/$name.db',
    version: 2,
    onUpgrade: (db, old, _) => _files(db),
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE records (id TEXT PRIMARY KEY, rev TEXT NOT NULL, payload BLOB NOT NULL)',
      );
      await _files(db);
    },
  );
  Future<SecretKey> _key(Transaction tx) async {
    final encoded = await _secure.read(key: name);
    if (encoded != null) return SecretKey(base64Decode(encoded));
    if ((await tx.query('records', columns: ['id'], limit: 1)).isNotEmpty) {
      throw const FormatException('设备密钥不可用，已保留原始资料');
    }
    final key = await _cipher.newSecretKey();
    await _secure.write(
      key: name,
      value: base64Encode(await key.extractBytes()),
    );
    return key;
  }

  @override
  Future<List<Memory>> read() async {
    final db = await _open();
    return db.transaction(_records);
  }

  Future<List<Memory>> _records(Transaction tx) async {
    final rows = await tx.query('records');
    if (rows.isEmpty) return <Memory>[];
    final key = await _key(tx);
    final result = <Memory>[];
    for (final row in rows) {
      final box = SecretBox.fromConcatenation(
        row['payload'] as Uint8List,
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _cipher.decrypt(
        box,
        secretKey: key,
        aad: utf8.encode('${row["id"]}:${row["rev"]}'),
      );
      final record = Memory.decode(jsonDecode(utf8.decode(clear)));
      if (record.id != row['id'] || record.revision != row['rev']) {
        throw const FormatException('资料校验失败');
      }
      result.add(record);
    }
    result.sort((a, b) => b.updated.compareTo(a.updated));
    return result;
  }

  Future<void> importNotion(Memory? before, Memory after) =>
      _write(before, after, null, notion: true);

  @override
  Future<void> write(Memory? before, Memory? after) =>
      _write(before, after, null);

  @override
  Future<void> attach(Memory memory, Uint8List bytes, {Memory? before}) =>
      _write(before, memory, bytes);

  @override
  Future<Uint8List> original(Memory memory) async {
    final db = await _open();
    return db.transaction((tx) async {
      final rows = await tx.rawQuery(
        'SELECT o.payload FROM originals o JOIN records r ON o.id=r.id WHERE r.id=? AND r.rev=?',
        [memory.id, memory.revision],
      );
      if (rows.isEmpty) throw const FormatException('原件不存在或已更新');
      final bytes = await _cipher.decrypt(
        SecretBox.fromConcatenation(
          rows.single['payload'] as Uint8List,
          nonceLength: 12,
          macLength: 16,
        ),
        secretKey: await _key(tx),
        aad: utf8.encode('original:${memory.id}:${memory.digest}'),
      );
      if (crypto.sha256.convert(bytes).toString() != memory.digest) {
        throw const FormatException('原件校验失败');
      }
      return Uint8List.fromList(bytes);
    });
  }

  Future<void> _write(
    Memory? before,
    Memory? after,
    Uint8List? bytes, {
    bool notion = false,
  }) async {
    if (after != null &&
        (bytes == null
            ? before?.digest != after.digest ||
                  before?.fileName != after.fileName
            : before?.digest != null ||
                  bytes.isEmpty ||
                  bytes.length > 10 * 1024 * 1024 ||
                  crypto.sha256.convert(bytes).toString() != after.digest)) {
      throw const FormatException('原件与记录不一致');
    }
    if (before == null && after == null ||
        before != null &&
            after != null &&
            (before.id != after.id || before.revision == after.revision)) {
      throw const FormatException('修改版本无效');
    }
    final db = await _open();
    await db.transaction((tx) async {
      const where = 'id = ? AND rev = ?';
      final args = [before?.id, before?.revision];
      if (after == null) {
        if (await tx.delete('records', where: where, whereArgs: args) != 1) {
          throw const FormatException('资料已变更，请刷新');
        }
        await tx.delete('originals', where: 'id = ?', whereArgs: [before!.id]);
        return;
      }
      if (notion) {
        final page = notionPageId(after.source);
        if (page == null ||
            before != null && notionPageId(before.source) != page ||
            (await _records(tx)).any(
              (m) => m.id != before?.id && notionPageId(m.source) == page,
            )) {
          throw const FormatException('页面已存在或来源已变更，请重新核对');
        }
      }
      final key = await _key(tx);
      if (bytes != null) {
        final tag = Uint8List.fromList(
          crypto.Hmac(
            crypto.sha256,
            await key.extractBytes(),
          ).convert(utf8.encode('duplicate:${after.digest}')).bytes,
        );
        if ((await tx.query(
          'originals',
          columns: ['id'],
          where: 'tag=?',
          whereArgs: [tag],
        )).isNotEmpty) {
          throw const FormatException('原件已存在，请在管理记忆中查看');
        }
        final file = await _cipher.encrypt(
          bytes,
          secretKey: key,
          aad: utf8.encode('original:${after.id}:${after.digest}'),
        );
        await tx.insert('originals', {
          'id': after.id,
          'tag': tag,
          'payload': Uint8List.fromList(file.concatenation()),
        });
      }
      final box = await _cipher.encrypt(
        utf8.encode(jsonEncode(after)),
        secretKey: key,
        aad: utf8.encode('${after.id}:${after.revision}'),
      );
      final values = {
        'id': after.id,
        'rev': after.revision,
        'payload': Uint8List.fromList(box.concatenation()),
      };
      if (before == null) {
        await tx.insert('records', values);
      } else if (await tx.update(
            'records',
            values,
            where: where,
            whereArgs: args,
          ) !=
          1) {
        throw const FormatException('资料已变更，请刷新');
      }
    });
  }
}
