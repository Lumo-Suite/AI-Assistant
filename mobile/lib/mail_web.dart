import 'statement.dart';
import 'mail_progress.dart';

Future<void> fetchIncremental(
  MailProgress p,
  Future<void> Function() checkpoint,
) => throw UnsupportedError('Web 不支持 IMAP');

Future<ImportPlan> scanMailbox(String host, String address, String password) =>
    throw UnsupportedError('请使用原生客户端');
