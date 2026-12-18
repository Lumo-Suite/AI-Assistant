import 'package:uuid/uuid.dart';

import 'actions.dart';
import 'agenda.dart';
import 'inbox.dart';
import 'ledger_data.dart';
import 'life_history.dart';

enum Subject {
  preference('偏好'),
  habit('习惯'),
  contact('联系人与关系'),
  project('项目'),
  goal('目标'),
  spend('消费'),
  seat('座位'),
  hotel('酒店'),
  decision('决策'),
  contract('合同'),
  identity('身份证'),
  passport('护照'),
  visa('签证'),
  driving('驾驶证'),
  insurance('保险与理赔'),
  vehicle('车辆与保养'),
  housing('住房与缴费'),
  parcel('订单与物流'),
  family('家庭事务'),
  pet('宠物照护'),
  customer('客户与跟进'),
  career('求职与面试'),
  purchase('购物与保修'),
  travel('旅行'),
  document('文档'),
  web('网页');

  const Subject(this.label);
  final String label;
  bool get protectedFile => sensitive || this == Subject.contract;
  bool get sensitive => switch (this) {
    identity || passport || visa || driving || insurance => true,
    _ => false,
  };
}

enum Origin {
  memory('记忆'),
  agenda('日程'),
  mail('邮件'),
  document('文档'),
  web('网页'),
  travel('旅行'),
  purchase('购买'),
  finance('账本');

  const Origin(this.label);
  final String label;
}

enum RepeatPeriod {
  once('不重复'),
  monthly('每月'),
  yearly('每年');

  const RepeatPeriod(this.label);
  final String label;
}

enum FamilyTask {
  schedule('家庭日程'),
  birthday('生日'),
  anniversary('纪念日'),
  gift('送礼'),
  shopping('采购'),
  vaccine('疫苗'),
  deworm('驱虫'),
  checkup('体检'),
  supplies('宠物用品');

  const FamilyTask(this.label);
  final String label;
  bool get pet => switch (this) {
    vaccine || deworm || checkup || supplies => true,
    _ => false,
  };
}

class Deadline {
  Deadline(
    this.action,
    this.due, {
    this.lead = 7,
    this.snoozed,
    this.completed,
    this.period = RepeatPeriod.once,
    int? anchor,
    this.lastFinished,
    this.task,
    this.assignee = '',
  }) : anchor = anchor ?? due.day {
    if (assignee.length > 40 ||
        assignee.trim() != assignee ||
        assignee.contains(RegExp(r'[\r\n]')) ||
        task == null && assignee.isNotEmpty) {
      throw const FormatException('请核对负责人');
    }
    if (action.trim().isEmpty ||
        action.length > 100 ||
        lead < 0 ||
        lead > 365 ||
        this.anchor < due.day ||
        this.anchor > 31) {
      throw const FormatException('请核对事项和提前天数');
    }
  }
  final String action;
  final FamilyTask? task;
  final String assignee;
  String get label => [
    if (task != null) task!.label,
    action,
    if (assignee.isNotEmpty) assignee,
  ].join(' · ');
  final DateTime due;
  final int lead;
  final RepeatPeriod period;
  final int anchor;
  final DateTime? lastFinished;
  final DateTime? snoozed, completed;
  DateTime get alert => snoozed ?? day(due, -lead);
  Deadline defer(DateTime until) => Deadline(
    action,
    due,
    lead: lead,
    snoozed: day(until),
    task: task,
    assignee: assignee,
    period: period,
    anchor: anchor,
    lastFinished: lastFinished,
  );
  Deadline finish(DateTime now) {
    if (period == RepeatPeriod.once) {
      return Deadline(
        action,
        due,
        lead: lead,
        completed: now,
        task: task,
        assignee: assignee,
      );
    }
    final stride = period == RepeatPeriod.monthly ? 1 : 12;
    final elapsed = (now.year - due.year) * 12 + now.month - due.month;
    var steps = elapsed ~/ stride;
    if (steps < 1) steps = 1;
    DateTime next;
    do {
      final month = due.month + stride * steps++;
      final end = DateTime(due.year, month + 1, 0).day;
      next = DateTime(due.year, month, anchor > end ? end : anchor);
    } while (!next.isAfter(day(now)));
    return Deadline(
      action,
      next,
      lead: lead,
      period: period,
      anchor: anchor,
      lastFinished: now,
      task: task,
      assignee: assignee,
    );
  }

  Deadline reset() => Deadline(
    action,
    due,
    task: task,
    assignee: assignee,
    lead: lead,
    period: period,
    anchor: anchor,
    lastFinished: lastFinished,
  );
  Map<String, dynamic> toJson() => {
    'action': action,
    if (task != null) 'task': task!.name,
    if (assignee.isNotEmpty) 'assignee': assignee,
    'due': isoDay(due),
    'lead': lead,
    if (period != RepeatPeriod.once) 'period': period.name,
    if (anchor != due.day) 'anchor': anchor,
    if (lastFinished != null) 'lastFinished': lastFinished!.toIso8601String(),
    if (snoozed != null) 'snoozed': isoDay(snoozed!),
    if (completed != null) 'completed': completed!.toIso8601String(),
  };
  factory Deadline.decode(Map<String, dynamic> j) {
    DateTime date(String value) {
      final d = DateTime.parse(value);
      if (isoDay(d) != value) throw const FormatException('无效日期');
      return d;
    }

    return Deadline(
      j['action'],
      date(j['due']),
      lead: j['lead'],
      task: j['task'] == null ? null : FamilyTask.values.byName(j['task']),
      assignee: j['assignee'] ?? '',
      period: RepeatPeriod.values.byName(j['period'] ?? 'once'),
      anchor: j['anchor'],
      lastFinished: j['lastFinished'] == null
          ? null
          : DateTime.parse(j['lastFinished']),
      snoozed: j['snoozed'] == null ? null : date(j['snoozed']),
      completed: j['completed'] == null ? null : DateTime.parse(j['completed']),
    );
  }
}

class Memory {
  Memory({
    String? id,
    required this.subject,
    required this.title,
    required this.body,
    required this.date,
    this.source = '',
    this.reason = '',
    bool? allowed,
    bool reminderOnly = false,
    this.archived = false,
    this.digest,
    this.fileName,
    this.deadlines = const [],
    this.activities = const [],
    String? revision,
    DateTime? created,
    DateTime? updated,
  }) : allowed = allowed ?? !subject.sensitive,
       reminderOnly = reminderOnly && !(allowed ?? !subject.sensitive),
       id = id ?? const Uuid().v4(),
       revision = revision ?? const Uuid().v4(),
       created = created ?? DateTime.now(),
       updated = updated ?? DateTime.now() {
    if (title.trim().isEmpty ||
        body.trim().isEmpty ||
        this.id.isEmpty ||
        this.revision.isEmpty) {
      throw const FormatException('请填写标题与内容');
    }
    if (deadlines.length > 100 ||
        deadlines
                .map(
                  (d) => (d.action.trim(), isoDay(d.due), d.task, d.assignee),
                )
                .toSet()
                .length !=
            deadlines.length) {
      throw const FormatException('到期事项重复或超过 100 条');
    }
    if (activities.length > 500) throw const FormatException('每条资料最多 500 项历史');
    History(activities);
    if (title.length > 200 ||
        body.length > 200000 ||
        reason.length > 2000 ||
        source.length > 2048) {
      throw const FormatException('内容过长，请分段保存');
    }
    if ((digest == null) != (fileName == null) ||
        digest != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest!)) {
      throw const FormatException('附件信息无效');
    }
    if (subject == Subject.web && link == null) {
      throw const FormatException('请输入完整的 HTTP 或 HTTPS 来源网址');
    }
  }
  final String id, revision, title, body, source, reason;
  final DateTime date, created, updated;
  final Subject subject;
  final bool allowed, archived, reminderOnly;
  final String? digest, fileName;
  final List<Deadline> deadlines;
  final List<Activity> activities;
  bool get searchable => allowed && !archived;
  Uri? get link {
    final url = Uri.tryParse(source.trim());
    return url != null &&
            ['http', 'https'].contains(url.scheme) &&
            url.host.isNotEmpty &&
            url.userInfo.isEmpty
        ? url
        : null;
  }

  Origin get origin => switch (subject) {
    Subject.web => Origin.web,
    Subject.document => Origin.document,
    Subject.purchase => Origin.purchase,
    Subject.travel || Subject.hotel || Subject.seat => Origin.travel,
    _ => Origin.memory,
  };
  Memory change({
    Subject? subject,
    String? title,
    String? body,
    String? source,
    String? reason,
    DateTime? date,
    bool? allowed,
    bool? reminderOnly,
    bool? archived,
    List<Deadline>? deadlines,
    List<Activity>? activities,
  }) => Memory(
    id: id,
    created: created,
    subject: subject ?? this.subject,
    title: title ?? this.title,
    body: body ?? this.body,
    source: source ?? this.source,
    reason: reason ?? this.reason,
    date: date ?? this.date,
    allowed:
        allowed ??
        (subject != null && subject != this.subject && subject.sensitive
            ? false
            : this.allowed),
    archived: archived ?? this.archived,
    reminderOnly:
        reminderOnly ??
        ((subject == null || subject == this.subject) && this.reminderOnly),
    digest: digest,
    fileName: fileName,
    deadlines: deadlines ?? this.deadlines,
    activities: activities ?? this.activities,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'subject': subject.name,
    'title': title,
    'body': body,
    'source': source,
    'reason': reason,
    'date': isoDay(date),
    'created': created.toIso8601String(),
    'updated': updated.toIso8601String(),
    'allowed': allowed,
    if (reminderOnly) 'reminderOnly': true,
    'archived': archived,
    if (digest != null) 'digest': digest,
    if (fileName != null) 'fileName': fileName,
    if (deadlines.isNotEmpty) 'deadlines': deadlines,
    if (activities.isNotEmpty) 'activities': activities,
  };
  factory Memory.decode(Map<String, dynamic> m) {
    final date = DateTime.parse(m['date']);
    if (m['id'] == null || m['revision'] == null || isoDay(date) != m['date']) {
      throw const FormatException('记忆格式错误');
    }
    return Memory(
      id: m['id'],
      revision: m['revision'],
      subject: Subject.values.byName(m['subject']),
      title: m['title'],
      body: m['body'],
      source: m['source'],
      reason: m['reason'],
      date: date,
      created: DateTime.parse(m['created']),
      updated: DateTime.parse(m['updated']),
      allowed: m['allowed'],
      reminderOnly: m['reminderOnly'] ?? false,
      archived: m['archived'] ?? false,
      digest: m['digest'],
      fileName: m['fileName'],
      deadlines: [for (final d in m['deadlines'] ?? []) Deadline.decode(d)],
      activities: [for (final v in m['activities'] ?? []) Activity.decode(v)],
    );
  }
}

class Citation {
  const Citation(
    this.origin,
    this.id,
    this.date,
    this.title,
    this.body,
    this.source, {
    this.memory,
    this.account,
  });
  final Origin origin;
  final String id, title, body, source;
  final DateTime? date;
  final Memory? memory;
  final int? account;
}

Iterable<Citation> library({
  required Iterable<Memory> memories,
  required Iterable<Entry> entries,
  Book? book,
  Map<int, ({String address, Inbox box})> mail = const {},
}) sync* {
  for (final m in memories.where((m) => m.searchable)) {
    yield Citation(
      m.origin,
      m.id,
      m.date,
      m.title,
      [
        m.body,
        if (m.reason.isNotEmpty) '原因 · ${m.reason}',
        for (final d in m.deadlines) '${d.label} · ${isoDay(d.due)}',
        if (m.activities.isNotEmpty) ...History(m.activities).summary,
        for (final v in m.activities) v.label,
      ].join('\n'),
      [m.subject.label, if (m.source.isNotEmpty) m.source].join(' · '),
      memory: m,
    );
  }
  for (final e in entries) {
    yield Citation(
      Origin.agenda,
      e.id,
      e.date,
      e.title,
      e.done ? '已完成' : '待办',
      '本机日程',
    );
  }
  for (final a in mail.entries) {
    if (!a.value.box.enabled) continue;
    for (final m in a.value.box.messages.values) {
      yield Citation(
        Origin.mail,
        m.key,
        m.sent,
        m.subject,
        m.preview,
        '${a.value.address} · ${m.sender}',
        account: a.key,
      );
    }
  }
  if (book == null) return;
  for (final b in book.items) {
    yield Citation(
      Origin.finance,
      b.id,
      b.date,
      b.note.isEmpty ? b.category : b.note,
      '${b.category} · ¥${yuan(b.netCents)}',
      '收支明细',
    );
  }
  for (final p in book.plans) {
    yield Citation(
      p.type.goal ? Origin.finance : Origin.travel,
      p.id,
      p.date,
      p.name,
      p.currency.format(p.amount),
      p.type.label,
    );
  }
}

class LibraryQuery {
  LibraryQuery(String input, {this.origin, this.start, this.end})
    : query = input.toLowerCase().trim() {
    final clean = query.replaceAll(
      RegExp(
        '帮我查一下|帮我查|帮我找|我之前|我上次|我住过|上次|以前|之前|请问|哪一家|哪家|哪里|哪个|什么时候|何时|多久|多少|什么|怎么|还有|当时|是否|哪些|是什么|到哪天|的|了|吗|呢|在|和|我|[，。？?!！]',
      ),
      ' ',
    );
    final split = clean.replaceAllMapped(
      RegExp('保修|酒店|合同|到期|合作|约定|偏好|座位|决策|发票|项目|航班|收据|租约'),
      (m) => ' ${m[0]} ',
    );
    terms = split.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toSet();
    if (terms.isEmpty && query.isNotEmpty) terms = {query};
  }
  final String query;
  final Origin? origin;
  final DateTime? start, end;
  late final Set<String> terms;
  List<Citation> search(Iterable<Citation> items) {
    final ranked = <(int, Citation)>[];
    for (final c in items) {
      if (c.memory?.searchable == false ||
          origin != null && c.origin != origin) {
        continue;
      }
      final date = c.date;
      if ((start != null || end != null) && date == null) continue;
      if (start != null && day(date!).isBefore(day(start!)) ||
          end != null && day(date!).isAfter(day(end!))) {
        continue;
      }
      final title = c.title.toLowerCase();
      final text =
          '$title ${c.body} ${c.source} ${date == null ? "" : isoDay(date)}'
              .toLowerCase();
      var score = 0;
      if (query.isNotEmpty && text.contains(query)) score += 100;
      for (final term in terms) {
        if (title.contains(term)) {
          score += 8;
        } else if (text.contains(term)) {
          score += 4;
        }
      }
      if (terms.isNotEmpty && score == 0) continue;
      ranked.add((score, c));
    }
    ranked.sort((a, b) {
      final cmp = b.$1.compareTo(a.$1);
      return cmp != 0
          ? cmp
          : (b.$2.date?.millisecondsSinceEpoch ?? 0).compareTo(
              a.$2.date?.millisecondsSinceEpoch ?? 0,
            );
    });
    return ranked.map((e) => e.$2).toList();
  }
}
