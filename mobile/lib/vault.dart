import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'ledger_data.dart';

Future<List<int>> _derive((String, List<int>) input) async {
  final algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );
  final key = await algorithm.deriveKey(
    secretKey: SecretKey(utf8.encode(input.$1)),
    nonce: input.$2,
  );
  return key.extractBytes();
}

Future<List<int>> derivePasswordBytes(String password, List<int> salt) =>
    compute(_derive, (password, salt));

class Vault {
  Vault._(this._key, this._salt);
  static const prefix = 'AI-LEDGER-1.';
  static final cipher = AesGcm.with256bits();
  final SecretKey _key;
  final List<int> _salt;
  static Future<Vault> create(String password) async {
    if (password.trim().length < 10) throw const FormatException('密码至少 10 位');
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    return Vault._(SecretKey(await derivePasswordBytes(password, salt)), salt);
  }

  Future<String> seal(Book book) async {
    final box = await cipher.encrypt(
      utf8.encode(jsonEncode(book)),
      secretKey: _key,
      aad: utf8.encode(prefix),
    );
    return prefix + base64Encode([..._salt, ...box.concatenation()]);
  }

  static Future<(Vault, Book)> open(String raw, String password) async {
    if (!raw.startsWith(prefix)) throw const FormatException('不是支持的账本备份');
    final bytes = base64Decode(raw.substring(prefix.length));
    if (bytes.length < 45) throw const FormatException('备份不完整');
    final salt = bytes.sublist(0, 16);
    final vault = Vault._(
      SecretKey(await derivePasswordBytes(password, salt)),
      salt,
    );
    return (vault, await vault.readVersion(raw));
  }

  Future<Book> readVersion(String raw) async {
    if (!raw.startsWith(prefix)) throw const FormatException('非加密账本');
    final bytes = base64Decode(raw.substring(prefix.length));
    if (bytes.length < 45 || !listEquals(bytes.sublist(0, 16), _salt)) {
      throw const FormatException('版本使用不同的账本密钥');
    }
    final box = SecretBox.fromConcatenation(
      bytes.sublist(16),
      nonceLength: 12,
      macLength: 16,
    );
    final plain = await cipher.decrypt(
      box,
      secretKey: _key,
      aad: utf8.encode(prefix),
    );
    return Book.decode(utf8.decode(plain));
  }
}
