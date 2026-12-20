import 'statement.dart';

import 'package:enough_mail/mime.dart' show MimeMessage;

import 'mail_progress.dart';

Future<MimeMessage> fetchMessage(
  MailProgress p,
  String key,
  Future<void> Function() checkpoint,
) => throw UnsupportedError('Web 不支持 IMAP');

Future<String> fetchOriginal(
  MailProgress p,
  String key,
  Future<void> Function() checkpoint,
) => throw UnsupportedError('Web 不支持 IMAP');

Future<void> fetchIncremental(
  MailProgress p,
  Future<void> Function() checkpoint, {
  Duration budget = const Duration(seconds: 16),
}) => throw UnsupportedError('Web 不支持 IMAP');

Future<ImportPlan> scanMailbox(String host, String address, String password) =>
    throw UnsupportedError('请使用原生客户端');
