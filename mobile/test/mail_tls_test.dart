import 'dart:convert';
import 'dart:io';

import 'package:ai_assistant/mail_progress.dart';
import 'package:ai_assistant/mail_scan.dart';
import 'package:enough_mail/imap.dart';
import 'package:flutter_test/flutter_test.dart';

// Redirect only the network destination, retaining the library's TLS checks.
class _LocalImap extends ImapClient {
  _LocalImap(this.endpoint, this.fixturePort, SecurityContext trust)
    : super(securityContext: trust);
  final String endpoint;
  final int fixturePort;
  @override
  connectToServer(
    String host,
    int port, {
    bool isSecure = true,
    Duration timeout = const Duration(seconds: 20),
  }) {
    expect(host, 'imap.team.invalid');
    expect(port, 993);
    expect(isSecure, isTrue);
    return super.connectToServer(
      endpoint,
      fixturePort,
      isSecure: isSecure,
      timeout: timeout,
    );
  }
}

void main() {
  test('custom host checks TLS before credentials for one-time and background reads', () async {
    final dir = await Directory.systemTemp.createTemp('assistant-imap-');
    addTearDown(() => dir.delete(recursive: true));
    final key = '${dir.path}/key.pem';
    final cert = '${dir.path}/cert.pem';
    Future<void> issue(List<String> args) async {
      final result = await Process.run(
        'openssl',
        args,
        workingDirectory: dir.path,
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
    }

    await issue([
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-sha256',
      '-subj',
      '/CN=Test IMAP CA',
      '-addext',
      'basicConstraints=critical,CA:TRUE',
      '-addext',
      'keyUsage=critical,keyCertSign,cRLSign',
      '-keyout',
      'ca.key',
      '-out',
      'ca.pem',
    ]);
    await issue([
      'req',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-subj',
      '/CN=localhost',
      '-keyout',
      key,
      '-out',
      'leaf.csr',
    ]);
    await File('${dir.path}/ext.cnf').writeAsString(
      'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost\n',
    );
    await issue([
      'x509',
      '-req',
      '-in',
      'leaf.csr',
      '-CA',
      'ca.pem',
      '-CAkey',
      'ca.key',
      '-CAcreateserial',
      '-days',
      '1',
      '-sha256',
      '-extfile',
      'ext.cnf',
      '-out',
      cert,
    ]);
    final identity = SecurityContext()
      ..useCertificateChain(cert)
      ..usePrivateKey(key);
    final trust = SecurityContext()
      ..setTrustedCertificates('${dir.path}/ca.pem');
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      identity,
    );
    addTearDown(server.close);
    final commands = <String>[];
    server.listen(
      (socket) {
        socket.write('* OK [CAPABILITY IMAP4rev1] Local mailbox\r\n');
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              final parts = line.split(' ');
              final tag = parts[0], op = parts[1];
              commands.add(op);
              if (op == 'LOGIN') {
                expect(line, contains('qa@team.invalid'));
                expect(line, contains('fixture'));
                socket.write('$tag OK LOGIN complete\r\n');
              } else if (op == 'EXAMINE') {
                socket.write(
                  '* 0 EXISTS\r\n* 0 RECENT\r\n* OK [UIDVALIDITY 45] UIDs\r\n* OK [UIDNEXT 1] next\r\n$tag OK [READ-ONLY] EXAMINE done\r\n',
                );
              } else if (op == 'CAPABILITY') {
                socket.write('* CAPABILITY IMAP4rev1\r\n$tag OK done\r\n');
              } else {
                socket.write('$tag BAD unsupported\r\n');
              }
            }, onDone: socket.destroy);
      },
      onError: (Object error) {
        expect(error, isA<HandshakeException>());
      },
    );
    const login = ('imap.team.invalid', 'qa@team.invalid', 'fixture');
    for (final sync in [true, false]) {
      final p = MailProgress(login);
      Future<void> scan(String endpoint) async {
        final transport = _LocalImap(endpoint, server.port, trust);
        if (sync) {
          await fetchIncremental(p, () async {}, transport: transport);
          expect(p.validity, 45);
        } else {
          final result = await scanMailbox(
            login.$1,
            login.$2,
            login.$3,
            transport: transport,
          );
          expect(result.rows, isEmpty);
        }
      }

      commands.clear();
      await expectLater(scan('127.0.0.1'), throwsA(isA<HandshakeException>()));
      expect(commands, isEmpty);
      await scan('localhost');
      expect(commands, containsAllInOrder(['LOGIN', 'EXAMINE']));
      expect(commands, isNot(contains('SELECT')));
    }
  });
}
