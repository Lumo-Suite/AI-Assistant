import 'package:enough_mail/mime.dart';

enum MailGroup {
  work('工作'),
  travel('出行'),
  finance('财务'),
  parcel('购物'),
  other('其他');

  const MailGroup(this.label);
  final String label;
}

MailGroup classifyMail(String text) {
  if (RegExp(
    '航班|登机|机票|酒店|入住|车票|高铁|车次|火车|flight|boarding|itinerary|reservation|hotel|train ticket',
    caseSensitive: false,
  ).hasMatch(text)) {
    return MailGroup.travel;
  }
  if (RegExp(
    '账单|发票|扣款|还款|续费|invoice|statement|receipt',
    caseSensitive: false,
  ).hasMatch(text)) {
    return MailGroup.finance;
  }
  if (RegExp(
    '快递|订单|物流|派送|delivery|shipment|order confirmation',
    caseSensitive: false,
  ).hasMatch(text)) {
    return MailGroup.parcel;
  }
  if (RegExp(
    '会议|审批|项目|合同|面试|meeting|interview|project|approval',
    caseSensitive: false,
  ).hasMatch(text)) {
    return MailGroup.work;
  }
  return MailGroup.other;
}

String _short(String? raw, int limit) => String.fromCharCodes(
  (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().runes.take(limit),
);

String messageText(MimeMessage mail) {
  final plain = mail.decodeTextPlainPart();
  if (plain != null && plain.trim().isNotEmpty) return plain.trim();
  return mail
          .decodeTextHtmlPart()
          ?.replaceAll(
            RegExp(
              r'<(style|script)\b[^>]*>.*?</\1>',
              caseSensitive: false,
              dotAll: true,
            ),
            ' ',
          )
          .replaceAll(
            RegExp(
              r'<(?:br\b[^>]*|/(?:p|tr|div|li)\s*)>',
              caseSensitive: false,
            ),
            '\n',
          )
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll('&nbsp;', ' ')
          .trim() ??
      '';
}

class InboxMessage {
  InboxMessage(
    this.key,
    this.sender,
    this.subject,
    this.preview,
    this.sent, {
    this.draft = '',
    this.replied = false,
    this.follow = false,
    this.bodyRead = true,
    this.star,
    this.briefUntil,
  });
  final String key, sender, subject, preview;
  final DateTime? sent;
  final String draft;
  final bool replied, follow;
  final bool bodyRead;
  final bool? star;
  final DateTime? briefUntil;
  bool hiddenInBrief(DateTime now) => briefUntil?.isAfter(now) == true;
  InboxMessage setBriefUntil(DateTime? until) => InboxMessage(
    key,
    sender,
    subject,
    preview,
    sent,
    draft: draft,
    bodyRead: bodyRead,
    follow: follow,
    replied: replied,
    star: star,
    briefUntil: until,
  );
  String get text => '$subject $preview';
  MailGroup get group => classifyMail(text);
  bool get priority =>
      star ??
      RegExp(
        '紧急|逾期|截止|取消|延误|改签|立即处理|urgent|deadline|cancelled|delayed',
        caseSensitive: false,
      ).hasMatch(text);
  bool get pending =>
      !replied &&
      (follow ||
          draft.isNotEmpty ||
          RegExp(
            '请回复|请确认|请查收并|please (reply|confirm)|rsvp',
            caseSensitive: false,
          ).hasMatch(text));
  bool get pinned => draft.isNotEmpty || follow || star == true;
  String get suggestion => switch (group) {
    MailGroup.travel => '您好，已收到行程信息。请确认最新安排及退改条件，谢谢。',
    MailGroup.finance => '您好，请提供对应的账单明细，方便我核对。谢谢。',
    MailGroup.work => '您好，已收到关于「$subject」的邮件。我会核对相关事项后回复。',
    MailGroup.parcel => '您好，请确认订单当前进度及预计送达时间，谢谢。',
    MailGroup.other => '您好，邮件已收到，谢谢。',
  };
  InboxMessage review({
    required String draft,
    required bool replied,
    required bool follow,
    required bool? star,
  }) => InboxMessage(
    key,
    sender,
    subject,
    preview,
    sent,
    draft: draft,
    bodyRead: bodyRead,
    replied: replied,
    follow: follow,
    star: star,
    briefUntil: replied ? null : briefUntil,
  );
  factory InboxMessage.read(
    int epoch,
    int uid,
    MimeMessage mail, {
    bool body = true,
  }) {
    final subject = _short(mail.decodeSubject(), 240);
    final sender = _short(mail.getHeaderValue('from'), 250);
    final content = body ? messageText(mail) : '';
    return InboxMessage(
      '$epoch:$uid',
      sender,
      subject.isEmpty ? '无主题' : subject,
      _short(content, 320),
      mail.decodeDate()?.toLocal(),
      bodyRead: body,
    );
  }
  Map<String, dynamic> toJson() => {
    'key': key,
    'sender': sender,
    'subject': subject,
    'preview': preview,
    'bodyRead': bodyRead,
    'sent': sent?.millisecondsSinceEpoch,
    'draft': draft,
    'follow': follow,
    'replied': replied,
    'star': star,
    if (briefUntil != null) 'briefUntil': briefUntil!.millisecondsSinceEpoch,
  };
  factory InboxMessage.decode(Map<String, dynamic> data) => InboxMessage(
    data['key'],
    data['sender'],
    data['subject'],
    data['preview'],
    data['sent'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(data['sent']),
    draft: data['draft'],
    bodyRead: data['bodyRead'] ?? data['preview'] != '',
    follow: data['follow'],
    replied: data['replied'],
    star: data['star'],
    briefUntil: data['briefUntil'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(data['briefUntil']),
  );
}

class Inbox {
  Inbox({this.enabled = false});
  bool enabled;
  final messages = <String, InboxMessage>{};
  void setEnabled(bool value) {
    enabled = value;
    if (!value) messages.clear();
  }

  void refresh(List<InboxMessage> latest) {
    if (!enabled) return;
    final updated = <String, InboxMessage>{};
    for (final m in latest) {
      final old = messages[m.key];
      updated[m.key] = old == null
          ? m
          : InboxMessage(
              m.key,
              m.sender,
              m.subject,
              m.preview.isEmpty ? old.preview : m.preview,
              m.sent,
              draft: old.draft,
              bodyRead: old.bodyRead || m.bodyRead,
              follow: old.follow,
              replied: old.replied,
              star: old.star,
              briefUntil: old.briefUntil,
            );
    }
    final now = DateTime.now();
    for (final m in messages.values.where(
      (m) => m.pinned || m.hiddenInBrief(now),
    )) {
      updated.putIfAbsent(m.key, () => m);
    }
    messages
      ..clear()
      ..addAll(updated);
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'messages': messages.values.toList(),
  };
  factory Inbox.decode(Map<String, dynamic>? data) {
    final result = Inbox(enabled: data?['enabled'] == true);
    if (result.enabled) {
      for (final row in data!['messages']) {
        final m = InboxMessage.decode(row);
        result.messages[m.key] = m;
      }
    }
    return result;
  }
}
