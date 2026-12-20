import 'ledger_data.dart';
import 'gmail_access.dart';
import 'inbox.dart';
import 'mail_trips.dart';
import 'microsoft_access.dart';
import 'reconciliation.dart';
import 'statement.dart';

const mailServers = {
  'Gmail': gmailHost,
  'iCloud': 'imap.mail.me.com',
  'QQ': 'imap.qq.com',
  '163': 'imap.163.com',
  '126': 'imap.126.com',
  '腾讯企业邮箱': 'imap.exmail.qq.com',
  '阿里邮箱': 'imap.aliyun.com',
  'Yahoo': 'imap.mail.yahoo.com',
};

String? imapHost(String input) {
  final host = input.trim().toLowerCase();
  if (host.length > 253 ||
      host == microsoftImapHost ||
      !RegExp(r'\.[a-z]{2,}$').hasMatch(host)) {
    return null;
  }
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  return host.split('.').every(label.hasMatch) ? host : null;
}

bool validMailbox(String address) =>
    address.length <= 254 &&
    RegExp(r'^[^<>@\s\x00-\x1f\x7f]+@[^<>@\s\x00-\x1f\x7f]+$')
        .hasMatch(address);

final billSubject = RegExp(
  '账单|发票|还款|invoice|statement|receipt',
  caseSensitive: false,
);
typedef MailLogin = (String, String, String);
typedef MailHeader = ({int uid, int? size, String subject});
const pendingLimit = 500;

ImportPlan alreadyBooked(Book book, ImportPlan pending) =>
    recordedMail(book, pending);

class MailProgress {
  MailProgress(MailLogin login, {this.googleOAuth = false}) : _login = login {
    if (googleOAuth && login.$1 != gmailHost) {
      throw const FormatException('Google 邮箱类型不匹配');
    }
  }
  final bool googleOAuth;
  Future<String> googleToken(
    Future<void> Function() checkpoint,
    Duration limit,
  ) async {
    if (!googleOAuth) throw const FormatException('请先登录 Google');
    final result = await gmailToken(
      login.$2,
      login.$3,
      now: DateTime.now(),
    ).timeout(limit);
    if (result.updated != null) {
      _login = (login.$1, login.$2, result.updated!);
      await checkpoint();
    }
    return result.access;
  }

  MailLogin _login;
  MailLogin get login => _login;
  String get accountLabel =>
      mailServers.containsValue(login.$1) || login.$1 == microsoftImapHost
      ? login.$2
      : '${login.$2} · ${login.$1}';
  Future<String> microsoftToken(
    Future<void> Function() checkpoint, {
    required DateTime now,
    required Future<MailGrant> Function(String) renew,
  }) async {
    if (login.$1 != microsoftImapHost) throw const FormatException('账户类型不匹配');
    final old = MailGrant.decode(login.$3);
    final next = await old.validAt(now, renew);
    if (old != next) {
      _login = (login.$1, login.$2, next.encode());
      await checkpoint();
    }
    return next.access;
  }

  Inbox inbox = Inbox();
  MailTrips trips = MailTrips();
  int? validity;
  int cursor = 0;
  int? partialUid;
  int offset = 0;
  int? lastSuccess;
  int? lastAttempt;
  bool paused = false;
  bool more = false;
  bool failed = false;
  final rows = <String, Bill>{};
  final cards = <String, Position>{};
  final warnings = <String>[];
  int get count => rows.length + cards.length;
  ImportPlan get plan =>
      ImportPlan(rows.values.toList(), [...warnings], cards.values.toList());

  Map<String, dynamic> toJson() => {
    'host': login.$1,
    'user': login.$2,
    'password': login.$3,
    if (googleOAuth) 'googleOAuth': true,
    if (inbox.enabled) 'inbox': inbox,
    if (inbox.enabled && trips.enabled) 'trips': trips,
    'validity': validity,
    'cursor': cursor,
    'partialUid': partialUid,
    'offset': offset,
    'success': lastSuccess,
    'attempt': lastAttempt,
    'paused': paused,
    'more': more,
    'failed': failed,
    'rows': rows.values.toList(),
    'cards': cards.values.toList(),
    'warnings': warnings,
  };

  factory MailProgress.decode(Map<String, dynamic> data) {
    final p =
        MailProgress((
            data['host'],
            data['user'],
            data['password'],
          ), googleOAuth: data['googleOAuth'] == true)
          ..inbox = Inbox.decode(data['inbox'])
          ..validity = data['validity']
          ..cursor = data['cursor']
          ..partialUid = data['partialUid']
          ..offset = data['offset'] ?? 0
          ..lastSuccess = data['success']
          ..lastAttempt = data['attempt'] ?? data['success']
          ..paused = data['paused'] ?? false
          ..failed = data['failed']
          ..more = data['more'];
    if (p.inbox.enabled) p.trips = MailTrips.decode(data['trips']);
    for (final raw in data['rows']) {
      final b = Bill.fromJson(raw);
      p.rows[b.id] = b;
    }
    for (final raw in data['cards']) {
      final c = Position.decode(raw);
      p.cards[c.id] = c;
    }
    p.warnings.addAll(List<String>.from(data['warnings']));
    return p;
  }

  void warn(String reason) {
    if (warnings.length == 50) warnings.removeAt(0);
    warnings.add(reason);
  }

  void acknowledge(ImportPlan reviewed) {
    for (final b in reviewed.rows) {
      rows.remove(b.id);
    }
    for (final c in reviewed.positions) {
      cards.remove(c.id);
    }
    for (final s in reviewed.skipped) {
      warnings.remove(s);
    }
  }

  Future<void> process({
    required int epoch,
    required int end,
    required List<MailHeader> headers,
    required Future<ImportPlan> Function(int) read,
    required Future<void> Function() checkpoint,
    required bool Function() outOfTime,
  }) async {
    if (validity != epoch) {
      if (validity != null) warn('邮箱编号已重置，重新检查最近 50 封');
      validity = epoch;
      cursor = 0;
      partialUid = null;
      offset = 0;
    }
    more = true;
    final ordered = [...headers]..sort((a, b) => a.uid.compareTo(b.uid));
    var fetched = 0;
    for (final h in ordered) {
      if (h.uid <= cursor || h.uid > end) continue;
      if (billSubject.hasMatch(h.subject)) {
        if (count >= pendingLimit || fetched >= 10 || outOfTime()) return;
        if (h.size == null || h.size! > 8 * 1024 * 1024) {
          warn('邮件 #${h.uid} · 大小未知或超过 8 MB');
        } else {
          fetched++;
          final plan = await read(h.uid);
          // A UID is immutable within one UIDVALIDITY epoch. Re-read just
          // that message when the next batch has room for the remaining rows.
          final start = partialUid == h.uid ? offset : 0;
          final length = plan.rows.length + plan.positions.length;
          for (var i = start; i < length; i++) {
            if (count >= pendingLimit) {
              partialUid = h.uid;
              offset = i;
              await checkpoint();
              return;
            }
            if (i < plan.rows.length) {
              final b = plan.rows[i];
              rows[b.id] = b;
            } else {
              final c = plan.positions[i - plan.rows.length];
              cards[c.id] = c;
            }
          }
          if (plan.skipped.isNotEmpty) {
            warn(
              '邮件 #${h.uid} · ${plan.skipped.first}（共 ${plan.skipped.length} 项）',
            );
          }
        }
        partialUid = null;
        offset = 0;
        cursor = h.uid;
        await checkpoint();
      } else {
        cursor = h.uid;
      }
    }
    cursor = end;
    partialUid = null;
    offset = 0;
    more = false;
  }
}
