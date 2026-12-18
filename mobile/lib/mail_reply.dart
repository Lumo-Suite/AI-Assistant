import 'package:enough_mail/mime.dart';

class ReplyTarget {
  const ReplyTarget(this.from, this.to);
  final String from, to;
  factory ReplyTarget.read(MimeMessage message) {
    String address(List<MailAddress>? values) {
      final email = values?.singleOrNull?.email.trim() ?? '';
      if (email.length > 254 ||
          !RegExp(r'^[A-Za-z0-9_+.-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
              .hasMatch(email)) {
        throw const FormatException('无法确认唯一回复地址，请使用邮箱客户端核对');
      }
      return email;
    }

    final from = address(message.from);
    final reply = message.getHeaderValue('reply-to') == null
        ? from
        : address(message.replyTo);
    return ReplyTarget(from, reply);
  }
  Uri compose(String subject, String body) {
    final title = subject.replaceAll(RegExp(r'[\r\n\x00-\x1f]'), ' ').trim();
    final line = RegExp(r'^re:', caseSensitive: false).hasMatch(title)
        ? title
        : 'Re: $title';
    final uri = Uri(
      scheme: 'mailto',
      path: to,
      query:
          'subject=${Uri.encodeComponent(line)}&body=${Uri.encodeComponent(body)}',
    );
    if (uri.toString().length > 8000) {
      throw const FormatException('草稿过长，请复制到邮箱客户端');
    }
    return uri;
  }
}
