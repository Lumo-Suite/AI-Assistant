import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'actions.dart';
import 'ledger_data.dart';

typedef Fields = Map<String, dynamic>;

String _hash(Object? data) =>
    crypto.sha256.convert(utf8.encode(jsonEncode(data))).toString();

class DeviceKey {
  DeviceKey._(this._pair, this.public);
  final SimpleKeyPair _pair;
  final String public;
  static final _exchange = X25519();
  static Future<DeviceKey> create([List<int>? seed]) async {
    final pair = seed == null
        ? await _exchange.newKeyPair()
        : await _exchange.newKeyPairFromSeed(seed);
    return DeviceKey._(
      pair,
      base64Url.encode((await pair.extractPublicKey()).bytes),
    );
  }

  Future<List<int>> seed() => _pair.extractPrivateKeyBytes();
  Future<SecretKey> derive(String remote, {String purpose = 'ledger'}) async {
    final bytes = base64Url.decode(remote);
    if (bytes.length != 32 ||
        remote == public ||
        base64Url.encode(bytes) != remote ||
        bytes.last > 127) {
      throw const FormatException('设备公钥无效');
    }
    final shared = await _exchange.sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(bytes, type: KeyPairType.x25519),
    );
    if ((await shared.extractBytes()).every((b) => b == 0)) {
      throw const FormatException('设备公钥无效');
    }
    final ids = [public, remote]..sort();
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      info: utf8.encode('assistant.$purpose.v1:${ids.join(":")}'),
    );
  }

  String fingerprint(String remote) =>
      _hash([public, remote]..sort()).substring(0, 20);
}

// Account balances, linked bills, settlements and household allocations must
// never be accepted independently.
Fields ledgerFields(Book b) {
  final raw = jsonDecode(jsonEncode(b)) as Fields;
  final related = <String>{
    for (final h in b.households.values) ...h.payers.keys,
    for (final item in b.items)
      if (item.accountId != null || b.linked(item.id)) item.id,
  };
  final items = raw.remove('items') as List;
  final budgets = raw.remove('budgets') as Fields;
  final linked = items.where((v) => related.contains(v['id'])).toList();
  return {
    for (final row in items)
      if (!related.contains(row['id'])) 'item:${row['id']}': row,
    for (final e in budgets.entries) 'budget:${e.key}': e.value,
    if (linked.isNotEmpty || raw.values.any((v) => v.isNotEmpty))
      'accounts': {...raw, 'items': linked},
  };
}

Book _assemble(Fields fields) {
  final group = (fields['accounts'] as Fields?) ?? {};
  final items = [
    ...?group['items'] as List?,
    for (final e in fields.entries)
      if (e.key.startsWith('item:')) e.value,
  ];
  final book = Book.decode(
    jsonEncode({
      ...group,
      'items': items,
      'budgets': {
        for (final e in fields.entries)
          if (e.key.startsWith('budget:')) e.key.substring(7): e.value,
      },
    }),
  );
  final checked = ledgerFields(book);
  if (checked.length != fields.length ||
      fields.entries.any((e) => _hash(checked[e.key]) != _hash(e.value))) {
    throw const FormatException('关联账目不完整，请核对后再合并');
  }
  return book;
}

class Channel {
  Channel(this.remote, {this.cursor = 0, this.hashes = const {}, this.sent});
  final String remote;
  final int cursor;
  final Map<String, String> hashes;
  final String? sent;
  bool changed(Book book) {
    final fields = ledgerFields(book);
    return fields.length != hashes.length ||
        fields.entries.any((e) => hashes[e.key] != _hash(e.value));
  }

  bool canSend(DeviceKey local) =>
      cursor == 0 ? local.public.compareTo(remote) < 0 : sent == null;
  Fields toJson() => {
    'remote': remote,
    'cursor': cursor,
    'hashes': hashes,
    if (sent != null) 'sent': sent,
  };
  factory Channel.decode(Fields j) => Channel(
    j['remote'],
    cursor: j['cursor'],
    hashes: Map<String, String>.from(j['hashes']),
    sent: j['sent'],
  );
  static final cipher = AesGcm.with256bits();
  static List<int> _aad(String from, String to, int cursor) =>
      utf8.encode(jsonEncode(['ledger-v1', from, to, cursor]));
  Future<Channel> send(DeviceKey local, Book book) async {
    if (!canSend(local)) throw const FormatException('请先接收对方的更新');
    final fields = ledgerFields(book);
    final next = fields.map((k, v) => MapEntry(k, _hash(v)));
    final changes = {
      for (final key in {...hashes.keys, ...fields.keys})
        if (hashes[key] != next[key]) key: fields[key],
    };
    final box = await cipher.encrypt(
      utf8.encode(jsonEncode(changes)),
      secretKey: await local.derive(remote),
      aad: _aad(local.public, remote, cursor + 1),
    );
    final packet = jsonEncode({
      'from': local.public,
      'to': remote,
      'cursor': cursor + 1,
      'box': base64Encode(box.concatenation()),
    });
    if (packet.length > 16 * 1024 * 1024) {
      throw const FormatException('更新超过 16 MB');
    }
    return Channel(remote, cursor: cursor + 1, hashes: next, sent: packet);
  }

  Future<DeltaReview> receive(
    DeviceKey local,
    Book book,
    Uint8List bytes,
  ) async {
    if (bytes.length > 16 * 1024 * 1024) throw const FormatException('更新文件过大');
    final packet = jsonDecode(utf8.decode(bytes)) as Fields;
    if (packet['from'] != remote ||
        packet['to'] != local.public ||
        packet['cursor'] != cursor + 1 ||
        canSend(local)) {
      throw const FormatException('设备或同步序号不匹配，请核对最新文件');
    }
    final clear = await cipher.decrypt(
      SecretBox.fromConcatenation(
        base64Decode(packet['box']),
        nonceLength: 12,
        macLength: 16,
      ),
      secretKey: await local.derive(remote),
      aad: _aad(remote, local.public, cursor + 1),
    );
    final changes = jsonDecode(utf8.decode(clear)) as Fields;
    final next = {...hashes};
    final here = ledgerFields(book);
    final rows = <DeltaRow>[];
    for (final e in changes.entries) {
      final name = e.key;
      if (name != 'accounts' &&
          !name.startsWith('budget:') &&
          !name.startsWith('item:')) {
        throw const FormatException('更新类型不受支持');
      }
      if (e.value == null) {
        if (!hashes.containsKey(name)) throw const FormatException('删除来源无效');
        next.remove(name);
      } else {
        next[name] = _hash(e.value);
      }
      final current = here[name] == null ? null : _hash(here[name]);
      if (current != next[name]) {
        rows.add(DeltaRow(name, here[name], e.value, current != hashes[name]));
      }
    }
    // Account data travels as a complete group. Validate incoming records
    // before the preview reads them, then validate the selected mix on merge.
    if (rows.isNotEmpty) {
      _assemble({
        for (final row in rows)
          if (row.remote != null) row.name: row.remote,
      });
    }
    return DeltaReview(
      here,
      rows,
      Channel(remote, cursor: cursor + 1, hashes: next),
    );
  }
}

class DeltaRow {
  DeltaRow(this.name, this.local, this.remote, this.conflict);
  final String name;
  final dynamic local, remote;
  final bool conflict;
  // An edit can remove evidence without deleting the bill itself.
  late final evidenceChanges = [
    if (name.startsWith('item:') && local != null && remote != null)
      for (final entry in const {
        'refunds': '退款',
        'voucher': '发票',
        'proofs': '对账凭据',
        'reference': '交易参考号',
      }.entries)
        if (jsonEncode(local[entry.key]) != jsonEncode(remote[entry.key]))
          '${entry.value}${remote[entry.key] == null
              ? "移除"
              : local[entry.key] == null
              ? "新增"
              : "变更"}',
  ];
  bool get needsDecision =>
      conflict ||
      remote == null ||
      name == 'accounts' ||
      evidenceChanges.isNotEmpty;
  String get label => name == 'accounts'
      ? '账户及关联资料'
      : name.startsWith('budget:')
      ? '预算 ${name.substring(7)}'
      : '流水';

  String billOutcome(bool useRemote) {
    final chosen = useRemote ? remote : local;
    if (chosen == null) return useRemote ? '确认后删除本机流水' : '确认后保留本机删除状态';
    final bill = Bill.fromJson(chosen);
    final action = useRemote
        ? (local == null && conflict ? '恢复流水' : '采用对方')
        : '保留本机';
    return '确认后$action · ¥${yuan(bill.cents)}'
        '${bill.netCents == bill.cents ? "" : " · 退款后净额 ¥${yuan(bill.netCents)}"}';
  }

  String describe(dynamic v) {
    if (v == null) return '无记录';
    if (name.startsWith('item:')) {
      return describeBill(v);
    }
    if (name.startsWith('budget:')) return '¥${yuan(v)}';
    return '${(v['positions'] as List).length} 个账户与账单 · ${(v['items'] as List).length} 笔关联流水';
  }

  static String describeBill(Fields v) {
    final bill = Bill.fromJson(v);
    final invoice = bill.voucher;
    return [
      '${v['date']} · ${bill.category} · ${bill.note} · ¥${yuan(bill.cents)}',
      if (bill.reference != null) '交易参考号 ${bill.reference}',
      for (final refund in bill.refunds)
        '退款 ¥${yuan(refund.cents)} · ${isoDay(refund.date)} · ${refund.arrived ? "已到账" : "待到账"}',
      if (invoice != null)
        '发票 ${invoice.number} · ${invoice.merchant} · ${isoDay(invoice.date)} · ${invoice.status.label}'
            '${invoice.project.isEmpty ? "" : " · ${invoice.project}"}'
            '${invoice.deduction.isEmpty ? "" : " · ${invoice.deduction}"}',
      for (final proof in bill.proofs)
        '对账凭据 ${isoDay(proof.date)} · ${proof.note}${proof.reference == null ? "" : " · ${proof.reference}"}',
    ].join('\n');
  }
}

class DeltaReview {
  DeltaReview(this._local, this.rows, this.next);
  final Fields _local;
  final List<DeltaRow> rows;
  final Channel next;
  // Moving a bill between independent and linked storage changes two keys.
  // Accepting just the removal can otherwise lose the bill entirely.
  late final Set<String> moved = _movedBills();
  Set<String> _movedBills() {
    final group = rows.where((row) => row.name == 'accounts').firstOrNull;
    if (group == null) return {};
    final linked = {
      for (final side in [group.local, group.remote])
        for (final bill in side?['items'] ?? []) 'item:${bill['id']}',
    };
    return {
      for (final row in rows)
        if (linked.contains(row.name)) row.name,
    };
  }

  bool get requiresReview =>
      rows.any((r) => r.needsDecision || !r.name.startsWith('item:'));
  Book merge(Map<String, bool> decisions) {
    final result = {..._local};
    for (final r in rows) {
      if (!decisions.containsKey(r.name)) {
        throw const FormatException('请逐项选择保留的版本');
      }
      if (moved.contains(r.name) &&
          decisions[r.name] != decisions['accounts']) {
        throw const FormatException('流水与账户关联变更须一起选择');
      }
      if (decisions[r.name] == true) {
        if (r.remote == null) {
          result.remove(r.name);
        } else {
          result[r.name] = r.remote;
        }
      }
    }
    return _assemble(result);
  }
}
