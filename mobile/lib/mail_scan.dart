import 'package:enough_mail/imap.dart';

import 'documents.dart';
import 'inbox.dart';
import 'microsoft_access.dart';
import 'mail_progress.dart';
import 'statement.dart';

Future<T> _readInbox<T>(
  MailProgress p,
  Future<void> Function() checkpoint,
  Future<T> Function(ImapClient, Mailbox, Duration) read,
) async {
  final (host, user, password) = p.login;
  final microsoft = host == microsoftImapHost;
  if (!microsoft && !mailServers.containsValue(host)) {
    throw const FormatException();
  }
  final client = ImapClient(isLogEnabled: false);
  const timeout = Duration(seconds: 12);
  try {
    final access = microsoft
        ? await p.microsoftToken(
            checkpoint,
            now: DateTime.now(),
            renew: (refresh) =>
                authorizeMicrosoft(address: user, refresh: refresh),
          )
        : null;
    await client.connectToServer(host, 993, isSecure: true).timeout(timeout);
    if (access == null) {
      await client.login(user, password).timeout(timeout);
    } else {
      await client.authenticateWithOAuth2(user, access).timeout(timeout);
    }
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
    return await read(client, box, timeout);
  } finally {
    try {
      await client.disconnect().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}

Future<MimeMessage> fetchMessage(
  MailProgress p,
  String key,
  Future<void> Function() checkpoint,
) async {
  if (!p.inbox.enabled || p.paused || !p.inbox.messages.containsKey(key)) {
    throw const FormatException('邮件不可用');
  }
  final parts = key.split(':');
  if (parts.length != 2 || int.parse(parts[1]) < 1) {
    throw const FormatException('邮件编号无效');
  }
  final epoch = int.parse(parts.first), uid = int.parse(parts.last);
  return _readInbox(
    p,
    checkpoint,
    (client, box, timeout) =>
        readSelectedMessage(client, box, timeout, epoch, uid),
  );
}

Future<MimeMessage> readSelectedMessage(
  ImapClient client,
  Mailbox box,
  Duration timeout,
  int epoch,
  int uid,
) async {
  if (box.uidValidity != epoch) throw const FormatException('邮箱编号已重置，请重新同步');
  final meta = await client.uidFetchMessage(
    uid,
    '(UID RFC822.SIZE)',
    responseTimeout: timeout,
  );
  final size = meta.messages.singleOrNull?.size;
  if (size == null || size > 8 * 1024 * 1024) {
    throw const FormatException('邮件已删除或超过 8 MB');
  }
  final result = await client.uidFetchMessage(
    uid,
    '(UID BODY.PEEK[])',
    responseTimeout: timeout,
  );
  final mail = result.messages.singleOrNull;
  if (mail == null || mail.uid != uid) throw const FormatException('邮件已删除');
  return mail;
}

Future<String> fetchOriginal(
  MailProgress p,
  String key,
  Future<void> Function() checkpoint,
) async {
  final text = messageText(await fetchMessage(p, key, checkpoint));
  return text.isEmpty ? '邮件无可显示的正文' : text;
}

Future<void> fetchIncremental(
  MailProgress p,
  Future<void> Function() checkpoint,
) async {
  final stopwatch = Stopwatch()..start();
  return _readInbox(
    p,
    checkpoint,
    (client, box, timeout) =>
        scanSelectedInbox(client, box, timeout, p, checkpoint, stopwatch),
  );
}

Future<void> scanSelectedInbox(
  ImapClient client,
  Mailbox box,
  Duration timeout,
  MailProgress p,
  Future<void> Function() checkpoint,
  Stopwatch stopwatch,
) async {
  const criteria = '(UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT)])';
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
      p.partialUid = null;
      p.offset = 0;
      p.validity = epoch;
      if (p.lastSuccess != null) p.warn('邮箱编号已重置，重新检查最近 50 封');
      p.cursor = headers.map((h) => h.uid).reduce((a, b) => a < b ? a : b) - 1;
      await checkpoint();
    }
  }
  final reusable = <int, MimeMessage>{};
  final small = {
    for (final h in headers)
      if (h.size != null && h.size! <= 256 * 1024) h.uid,
  };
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
      final message = result.messages.singleOrNull;
      if (message == null || message.uid != uid) {
        throw const FormatException('邮件编号不一致');
      }
      if (p.inbox.enabled && small.contains(uid)) {
        reusable[uid] = message;
        if (reusable.length > 5) reusable.remove(reusable.keys.first);
      }
      try {
        return await parseMail(message);
      } catch (_) {
        return ImportPlan([], ['无法识别邮件内容']);
      }
    },
  );
  if (end < last) p.more = true;
  if (p.inbox.enabled && stopwatch.elapsed.inSeconds < 16) {
    final entries = <InboxMessage>[];
    if (box.messagesExists > 0) {
      final recent = await client.fetchRecentMessages(
        messageCount: 49,
        criteria:
            '(UID RFC822.SIZE BODY.PEEK[HEADER.FIELDS (SUBJECT FROM DATE)])',
        responseTimeout: timeout,
      );
      var fetched = 0;
      for (final header in recent.messages.reversed) {
        final uid = header.uid;
        if (uid == null) continue;
        try {
          var m = InboxMessage.read(epoch, uid, header, body: false);
          if ((p.inbox.messages[m.key]?.bodyRead != true ||
                  p.trips.needs(m.key)) &&
              header.size != null &&
              header.size! <= 256 * 1024 &&
              fetched < 5 &&
              stopwatch.elapsed.inSeconds < 16) {
            fetched++;
            final original =
                reusable.remove(uid) ??
                (await client.uidFetchMessage(
                  uid,
                  '(UID BODY.PEEK[])',
                  responseTimeout: timeout,
                )).messages.singleOrNull;
            if (original != null && original.uid == uid) {
              m = InboxMessage.read(epoch, uid, original);
              if (p.trips.needs(m.key)) {
                try {
                  p.trips.collect(original, p.login.$2, m.key, DateTime.now());
                } catch (_) {
                  p.warn('邮件 #$uid · 行程提取失败');
                  p.trips.markScanned(m.key);
                }
              }
            }
          }
          entries.add(m);
        } on FormatException {
          p.warn('邮件 #$uid · 摘要解析失败');
        }
      }
    }
    p.inbox.refresh(entries);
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
