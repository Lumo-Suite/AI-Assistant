import 'ledger_data.dart';
import 'statement.dart';

const mailServers = {
  'Gmail': 'imap.gmail.com',
  'iCloud': 'imap.mail.me.com',
  'QQ': 'imap.qq.com',
  '163': 'imap.163.com',
  'Yahoo': 'imap.mail.yahoo.com',
};

final billSubject = RegExp(
  '账单|发票|还款|invoice|statement|receipt',
  caseSensitive: false,
);
typedef MailLogin = (String, String, String);
typedef MailHeader = ({int uid, int? size, String subject});

class MailProgress {
  MailProgress(this.login);
  final MailLogin login;
  int? validity;
  int cursor = 0;
  int? lastSuccess;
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
    'validity': validity,
    'cursor': cursor,
    'success': lastSuccess,
    'more': more,
    'failed': failed,
    'rows': rows.values.toList(),
    'cards': cards.values.toList(),
    'warnings': warnings,
  };

  factory MailProgress.decode(Map<String, dynamic> data) {
    final p = MailProgress((data['host'], data['user'], data['password']))
      ..validity = data['validity']
      ..cursor = data['cursor']
      ..lastSuccess = data['success']
      ..failed = data['failed']
      ..more = data['more'];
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
    }
    more = true;
    final ordered = [...headers]..sort((a, b) => a.uid.compareTo(b.uid));
    var fetched = 0;
    for (final h in ordered) {
      if (h.uid <= cursor || h.uid > end) continue;
      if (billSubject.hasMatch(h.subject)) {
        if (count >= 500 || fetched >= 10 || outOfTime()) return;
        if (h.size == null || h.size! > 8 * 1024 * 1024) {
          warn('邮件 #${h.uid} · 大小未知或超过 8 MB');
        } else {
          fetched++;
          final plan = await read(h.uid);
          for (final b in plan.rows) {
            rows[b.id] = b;
          }
          for (final c in plan.positions) {
            cards[c.id] = c;
          }
          if (plan.skipped.isNotEmpty) {
            warn(
              '邮件 #${h.uid} · ${plan.skipped.first}（共 ${plan.skipped.length} 项）',
            );
          }
        }
        cursor = h.uid;
        await checkpoint();
      } else {
        cursor = h.uid;
      }
    }
    cursor = end;
    more = false;
  }
}
