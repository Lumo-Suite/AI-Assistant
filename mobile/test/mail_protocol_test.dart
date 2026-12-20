import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_scan.dart';
import 'package:enough_mail/imap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('IMAP read-only mailbox, MIME CSV, incremental replay and UID reset', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final commands = <String>[];
    final csv = base64Encode(
      utf8.encode(
        '交易时间,交易对方,收/支,金额(元),当前状态\r\n2026-12-11,咖啡,支出,12.30,支付成功\r\n',
      ),
    );
    const header =
        'Subject: December statement\r\nFrom: Office <test@example.invalid>\r\nDate: Fri, 11 Dec 2026 10:00:00 +0800\r\n';
    final body =
        '${header}MIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary="testpart"\r\n\r\n--testpart\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nYour statement is ready.\r\n--testpart\r\nContent-Type: text/csv; name="sample.csv"\r\nContent-Disposition: attachment; filename="sample.csv"\r\nContent-Transfer-Encoding: base64\r\n\r\n$csv\r\n--testpart--\r\n';
    var epoch = 45;
    var count = 1;
    server.listen((socket) {
      socket.write('* OK [CAPABILITY IMAP4rev1] Local test\r\n');
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            final tag = line.split(' ').first;
            final command = line.substring(tag.length + 1);
            commands.add(command);
            if (command.startsWith('EXAMINE ')) {
              socket.write(
                '* $count EXISTS\r\n* 0 RECENT\r\n* OK [UIDVALIDITY $epoch] UIDs\r\n* OK [UIDNEXT ${count + 1}] next\r\n$tag OK [READ-ONLY] EXAMINE done\r\n',
              );
            } else if (command.contains('FETCH ')) {
              final fields = RegExp(r'BODY\.PEEK\[([^\]]*)\]')
                  .firstMatch(command);
              final selected = command.split('FETCH ')[1].split(' ').first;
              for (var uid = 1; uid <= count; uid++) {
                if (selected.split(':').first != '1' &&
                    selected.split(':').first != uid.toString()) {
                  continue;
                }
                if (!selected.contains(':') && selected != uid.toString()) {
                  continue;
                }
                final section = fields?[1];
                final value = section == '' ? body : '$header\r\n';
                final literal = fields == null
                    ? ''
                    : ' BODY[$section] {${utf8.encode(value).length}}\r\n$value';
                socket.write(
                  '* $uid FETCH (UID $uid RFC822.SIZE ${body.length}$literal)\r\n',
                );
              }
              socket.write('$tag OK FETCH complete\r\n');
            } else if (command.startsWith('LOGOUT')) {
              socket.write('* BYE closing\r\n$tag OK LOGOUT complete\r\n');
            } else {
              socket.write('$tag BAD Unsupported\r\n');
            }
          }, onDone: socket.destroy);
    });
    final client = ImapClient(isLogEnabled: false);
    const timeout = Duration(seconds: 3);
    try {
      await client
          .connectToServer(server.address.address, server.port, isSecure: false)
          .timeout(timeout);
      Future<Mailbox> examine() => client
          .examineMailbox(
            Mailbox(
              encodedName: 'INBOX',
              encodedPath: 'INBOX',
              flags: [],
              pathSeparator: '/',
            ),
          )
          .timeout(timeout);
      final p = MailProgress((
        'test.invalid',
        'test@example.invalid',
        'unused',
      ));
      p.inbox.setEnabled(true);
      Future<void> check() async => scanSelectedInbox(
        client,
        await examine(),
        timeout,
        p,
        () async {},
        Stopwatch()..start(),
      );
      await check();
      expect(p.rows.values.single.cents, -1230);
      expect(p.inbox.messages.keys, ['45:1']);
      expect(p.cursor, 1);
      final reads = commands.where((v) => v.contains('BODY.PEEK[]')).length;
      expect(reads, 1);
      final selected = await examine();
      final total = commands.length;
      await scanSelectedInbox(
        client,
        selected,
        timeout,
        p,
        () async {},
        Stopwatch()..start(),
        budget: Duration.zero,
      );
      expect(commands.length, total);
      expect(p.more, isTrue);
      expect(p.inbox.messages.keys, ['45:1']);
      await check();
      expect(p.more, isFalse);
      expect(
        commands.where((v) => v.contains('BODY.PEEK[]')),
        hasLength(reads),
      );
      count = 2;
      await check();
      expect(p.cursor, 2);
      expect(commands.where((v) => v.contains('BODY.PEEK[]')), hasLength(2));
      expect(p.inbox.messages, hasLength(2));
      expect(p.rows, hasLength(1));
      final mail = await readSelectedMessage(
        client,
        await examine(),
        timeout,
        epoch,
        2,
      );
      expect(mail.decodeTextPlainPart(), contains('statement is ready'));
      epoch++;
      await expectLater(
        readSelectedMessage(client, await examine(), timeout, epoch - 1, 2),
        throwsFormatException,
      );
      expect(
        commands.any(
          (v) =>
              v.startsWith('SELECT ') ||
              v.contains('BODY[]') ||
              v.contains('STORE '),
        ),
        isFalse,
      );
    } finally {
      await client.disconnect();
      await server.close();
    }
  });
}
