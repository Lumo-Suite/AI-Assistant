import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import 'actions.dart';
import 'ledger_data.dart';
import 'ledger_delta.dart';

enum FamilyRole {
  reader('只读'),
  editor('编辑'),
  manager('管理');

  const FamilyRole(this.label);
  final String label;
}

String _digest(Object data) =>
    sha256.convert(utf8.encode(jsonEncode(data))).toString();

// Build an allowlist projection. Even transaction identifiers may be private.
Fields _snapshot(Book book, String month) {
  final family = book.households[month];
  if (family == null) throw const FormatException('请先设置家庭预算');
  return {
    'month': month,
    'members': family.members,
    'budget': family.budget,
    'expenses': [
      for (final bill in book.items)
        if (family.payers.containsKey(bill.id))
          [isoDay(bill.date), -bill.netCents, family.payers[bill.id]],
    ],
  };
}

class FamilyGrant {
  FamilyGrant._(
    this.month,
    this.member,
    this.remote,
    this.role,
    this.id,
    this.base,
  );
  final String month, member, remote, id, base;
  final FamilyRole role;
  String get slot => 'family:$month:${_digest(member)}';
  factory FamilyGrant.issue(
    Book book,
    String month,
    String member,
    String remote,
    FamilyRole role,
  ) {
    if (book.households[month]?.members.contains(member) != true) {
      throw const FormatException('成员不存在');
    }
    return FamilyGrant._(
      month,
      member,
      remote,
      role,
      const Uuid().v4(),
      _digest(_snapshot(book, month)),
    );
  }
  Fields toJson() => {
    'month': month,
    'member': member,
    'remote': remote,
    'role': role.name,
    'id': id,
    'base': base,
  };
  factory FamilyGrant.decode(Fields j) => FamilyGrant._(
    j['month'],
    j['member'],
    j['remote'],
    FamilyRole.values.byName(j['role']),
    j['id'],
    j['base'],
  );

  Fields _check(Book book) {
    final snapshot = _snapshot(book, month);
    if (_digest(snapshot) != base) throw const FormatException('家庭账目已变化，请重新授权');
    return snapshot;
  }

  Future<Uint8List> invite(DeviceKey owner, Book book) =>
      _seal(owner, remote, 'invite', {'grant': toJson(), 'data': _check(book)});

  Future<FamilyChange> review(
    DeviceKey owner,
    Book book,
    Uint8List packet,
  ) async {
    final (from, data) = await _open(owner, 'reply', packet);
    if (from != remote || data['id'] != id) {
      throw const FormatException('设备或授权已变更');
    }
    _check(book);
    final change = FamilyChange(
      this,
      data['day'],
      data['amount'],
      data['budget'],
    );
    change.validate();
    return change;
  }
}

class FamilyView {
  FamilyView._(
    this.owner,
    this.grant,
    this.budget,
    this.members,
    this.expenses,
  );
  final String owner;
  final FamilyGrant grant;
  final int budget;
  final List<String> members;
  final List<({String day, int amount, String payer})> expenses;

  static Future<FamilyView> open(DeviceKey local, Uint8List packet) async {
    final (owner, data) = await _open(local, 'invite', packet);
    final grant = FamilyGrant.decode(data['grant']);
    final view = data['data'] as Fields;
    final family = Household(
      List<String>.from(view['members']),
      view['budget'],
    );
    if (grant.remote != local.public ||
        grant.base != _digest(view) ||
        grant.month != view['month'] ||
        !family.members.contains(grant.member)) {
      throw const FormatException('家庭授权不匹配');
    }
    return FamilyView._(owner, grant, family.budget, family.members, [
      for (final e in view['expenses'])
        (day: e[0] as String, amount: e[1] as int, payer: e[2] as String),
    ]);
  }

  Future<Uint8List> reply(
    DeviceKey local, {
    String? day,
    int? amount,
    int? budget,
  }) {
    FamilyChange(grant, day, amount, budget).validate();
    return _seal(local, owner, 'reply', {
      'id': grant.id,
      'day': day,
      'amount': amount,
      'budget': budget,
    });
  }
}

class FamilyChange {
  FamilyChange(this.grant, this.day, this.amount, this.budget);
  final FamilyGrant grant;
  final String? day;
  final int? amount, budget;
  void validate() {
    if (grant.role == FamilyRole.reader ||
        budget != null && grant.role != FamilyRole.manager) {
      throw const FormatException('该成员没有此权限');
    }
    if (day == null && amount == null && budget == null) {
      throw const FormatException('请填写变更');
    }
    final date = DateTime.tryParse(day ?? '');
    if ((day != null || amount != null) &&
        (date == null ||
            isoDay(date) != day ||
            Book.key(date) != grant.month ||
            amount == null)) {
      throw const FormatException('请填写当月日期与支出');
    }
    for (final value in [amount, budget].whereType<int>()) {
      if (value < 1 || value > 99999999999) {
        throw const FormatException('金额超出范围');
      }
    }
  }

  Book apply(Book book) {
    validate();
    grant._check(book);
    final family = book.households[grant.month]!;
    final bill = amount == null
        ? null
        : Bill(DateTime.parse(day!), '其他', -amount!, '家庭支出 · ${grant.member}');
    final next = Household(family.members, budget ?? family.budget, {
      ...family.payers,
      if (bill != null) bill.id: grant.member,
    });
    return book.copy(
      items: [?bill, ...book.items],
      households: {...book.households, grant.month: next},
    );
  }
}

const familyFileLimit = 4 * 1024 * 1024;

class HealthSummary {
  HealthSummary(this.member, Iterable<String> lines)
    : lines = List.unmodifiable(lines) {
    if (member.trim().isEmpty ||
        member.length > 200 ||
        this.lines.isEmpty ||
        this.lines.length > 500 ||
        this.lines.any((s) => s.trim().isEmpty || s.length > 8192)) {
      throw const FormatException('请核对成员与所选摘要，每次最多 500 条');
    }
  }
  final String member;
  final List<String> lines;
  Future<Uint8List> seal(DeviceKey sender, String recipient) => _seal(
    sender,
    recipient,
    'health-summary-v1',
    {'member': member, 'lines': lines},
  );
  static Future<HealthSummary> open(
    DeviceKey recipient,
    String sender,
    Uint8List packet,
  ) async {
    final (from, data) = await _open(recipient, 'health-summary-v1', packet);
    if (from != sender) throw const FormatException('发送设备不匹配');
    return HealthSummary(data['member'], List<String>.from(data['lines']));
  }
}

List<int> _aad(String type, String from, String to) =>
    utf8.encode(jsonEncode(['family-v1', type, from, to]));
Future<Uint8List> _seal(
  DeviceKey local,
  String remote,
  String type,
  Fields data,
) async {
  final box = await AesGcm.with256bits().encrypt(
    utf8.encode(jsonEncode(data)),
    secretKey: await local.derive(remote, purpose: 'family'),
    aad: _aad(type, local.public, remote),
  );
  final bytes = utf8.encode(
    jsonEncode({
      'from': local.public,
      'box': base64Encode(box.concatenation()),
    }),
  );
  if (bytes.length > familyFileLimit) {
    throw const FormatException('共享文件超过 4 MB');
  }
  return bytes;
}

Future<(String, Fields)> _open(
  DeviceKey local,
  String type,
  Uint8List packet,
) async {
  if (packet.length > familyFileLimit) {
    throw const FormatException('共享文件超过 4 MB');
  }
  final data = jsonDecode(utf8.decode(packet)) as Fields;
  final from = data['from'] as String;
  final bytes = await AesGcm.with256bits().decrypt(
    SecretBox.fromConcatenation(
      base64Decode(data['box']),
      nonceLength: 12,
      macLength: 16,
    ),
    secretKey: await local.derive(from, purpose: 'family'),
    aad: _aad(type, from, local.public),
  );
  return (from, jsonDecode(utf8.decode(bytes)) as Fields);
}
