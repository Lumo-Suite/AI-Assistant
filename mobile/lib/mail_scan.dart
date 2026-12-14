import 'package:enough_mail/imap.dart';

import 'documents.dart';
import 'mail_progress.dart';
import 'statement.dart';

Future<void> fetchIncremental(
  MailProgress p,
  Future<void> Function() checkpoint,
) async {
  final (host, user, password) = p.login;
  if (!mailServers.containsValue(host)) throw const FormatException();
  final client = ImapClient(isLogEnabled: false);
  final stopwatch = Stopwatch()..start();
  const timeout = Duration(seconds: 12);
  const criteria = '(UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT)])';
  try {
    await client.connectToServer(host, 993, isSecure: true).timeout(timeout);
    await client.login(user, password).timeout(timeout);
    final box = await client
        .examineMailbox(
          Mailbox(
            encodedName: 'INBOX',
            encodedPath: 'INBOX',
            flags: [],
            pathSeparator: '/',
          ),
        )
        .timeout(timeout);
    final epoch = box.uidValidity!, last = box.uidNext! - 1;
    final fresh = p.validity != epoch;
    final end = fresh || last <= p.cursor + 500 ? last : p.cursor + 500;
    final headers = <MailHeader>[];
    if (box.messagesExists > 0 && (fresh || last > p.cursor)) {
      final result = fresh
          ? await client.fetchRecentMessages(
              messageCount: 49,
              criteria: criteria,
              responseTimeout: timeout,
            )
          : await client.uidFetchMessages(
              MessageSequence.fromRange(p.cursor + 1, end),
              criteria,
              responseTimeout: timeout,
            );
      for (final m in result.messages) {
        headers.add((
          uid: m.uid!,
          size: m.size,
          subject: m.decodeSubject() ?? '',
        ));
      }
      if (fresh && headers.isNotEmpty) {
        p.validity = epoch;
        if (p.lastSuccess != null) p.warn('邮箱编号已重置，重新检查最近 50 封');
        p.cursor =
            headers.map((h) => h.uid).reduce((a, b) => a < b ? a : b) - 1;
        await checkpoint();
      }
    }
    await p.process(
      epoch: epoch,
      end: end,
      headers: headers,
      checkpoint: checkpoint,
      outOfTime: () => stopwatch.elapsed.inSeconds >= 16,
      read: (uid) async {
        final result = await client.uidFetchMessage(
          uid,
          '(UID BODY.PEEK[])',
          responseTimeout: timeout,
        );
        if (result.messages.isEmpty) return ImportPlan([], ['邮件已移除']);
        try {
          return await parseMail(result.messages.single);
        } catch (_) {
          return ImportPlan([], ['无法识别邮件内容']);
        }
      },
    );
    if (end < last) p.more = true;
  } finally {
    try {
      await client.disconnect().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}

Future<ImportPlan> scanMailbox(
  String host,
  String address,
  String password,
) async {
  final client = ImapClient(isLogEnabled: false);
  final plans = <ImportPlan>[], errors = <String>[];
  try {
    await client
        .connectToServer(host, 993, isSecure: true)
        .timeout(const Duration(seconds: 18));
    await client.login(address, password).timeout(const Duration(seconds: 20));
    final box = await client.examineMailbox(
      Mailbox(
        encodedName: 'INBOX',
        encodedPath: 'INBOX',
        flags: [],
        pathSeparator: '/',
      ),
    );
    if (box.messagesExists == 0) return ImportPlan([], []);
    final recent = await client.fetchRecentMessages(
      messageCount: 49,
      criteria: '(UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT)])',
    );
    final candidates = recent.messages
        .where(
          (m) => m.uid != null && billSubject.hasMatch(m.decodeSubject() ?? ''),
        )
        .toList()
        .reversed;
    for (final message in candidates.take(10)) {
      if ((message.size ?? 0) > 8 * 1024 * 1024) {
        errors.add('跳过超过 8 MB 的邮件');
        continue;
      }
      try {
        final result = await client.uidFetchMessage(
          message.uid!,
          '(UID BODY.PEEK[])',
          responseTimeout: const Duration(seconds: 25),
        );
        plans.add(await parseMail(result.messages.single));
      } catch (_) {
        errors.add('一封邮件未能读取');
      }
    }
    return ImportPlan(plans.expand((e) => e.rows).toList(), [
      ...errors,
      ...plans.expand((e) => e.skipped),
    ], plans.expand((e) => e.positions).toList());
  } finally {
    await client.disconnect();
  }
}
