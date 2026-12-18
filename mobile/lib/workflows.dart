import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'actions.dart';
import 'agenda.dart';
import 'build_feed.dart';
import 'brief_calendar.dart';
import 'office_calendar.dart';
import 'inbox.dart';
import 'knowledge.dart';
import 'ledger_data.dart';

enum Trigger {
  large('大额消费', '核实大额支出'),
  report('上月月报', '查看上月收支报告'),
  invoice('发票匹配', '核对发票与报销进度'),
  flight('航班邮件', '确认最新航班和出发时间'),
  hotel('酒店邮件', '核对入住与免费取消期限'),
  card('信用卡还款', '核对信用卡还款'),
  renewal('订阅续费', '检查订阅续费'),
  meeting('会议邮件', '核对时间冲突与会前材料'),
  minutes('会议纪要', '整理会后行动项'),
  parcel('购物物流', '核对收货、退换和保修'),
  build('构建失败', '检查构建日志并安排重试'),
  passport('护照有效期', '核对证件与入境要求');

  const Trigger(this.label, this.title);
  final String label, title;
  bool get supportsRecords => this == passport || this == parcel;
  bool get supportsCalendar => this == meeting || this == minutes;
}

Trigger? parseTrigger(String s) {
  for (final (pattern, trigger) in [
    ('发票|报销', Trigger.invoice),
    ('月报|每月报告', Trigger.report),
    ('航班|机票', Trigger.flight),
    ('酒店|入住', Trigger.hotel),
    ('信用卡|还款', Trigger.card),
    ('订阅|续费', Trigger.renewal),
    ('会后|纪要', Trigger.minutes),
    ('会议', Trigger.meeting),
    ('快递|购物|保修|物流', Trigger.parcel),
    ('构建|编译', Trigger.build),
    ('护照', Trigger.passport),
    ('消费|支出|大额|花费', Trigger.large),
  ]) {
    if (RegExp(pattern).hasMatch(s)) return trigger;
  }
  return null;
}

class Rule {
  const Rule(
    this.trigger, {
    this.active = true,
    this.automatic = false,
    this.records = false,
    this.calendar = false,
    this.remoteBuilds = false,
    this.threshold = 100000,
    this.title = '',
  });
  final Trigger trigger;
  final bool active;
  final bool automatic;
  final bool records;
  final bool calendar;
  final bool remoteBuilds;
  final int threshold;
  final String title;
  String get task => title.trim().isEmpty ? trigger.title : title.trim();
  Rule enabled(bool v) => Rule(
    trigger,
    active: v,
    automatic: automatic,
    records: records,
    calendar: calendar,
    remoteBuilds: remoteBuilds,
    threshold: threshold,
    title: title,
  );
  Map<String, dynamic> toJson() => {
    'trigger': trigger.name,
    'active': active,
    'automatic': automatic,
    if (records) 'records': true,
    if (calendar) 'calendar': true,
    if (remoteBuilds) 'remoteBuilds': true,
    'threshold': threshold,
    'title': title,
  };
  factory Rule.decode(Map<String, dynamic> value) => Rule(
    Trigger.values.byName(value['trigger']),
    active: value['active'],
    automatic: value['automatic'] ?? false,
    records: value['records'] ?? false,
    calendar: value['calendar'] ?? false,
    remoteBuilds: value['remoteBuilds'] ?? false,
    threshold: value['threshold'],
    title: value['title'],
  );
  factory Rule.suggest(String input) {
    final trigger = parseTrigger(input);
    if (trigger == null) throw const FormatException('未识别规则，请选择触发条件');
    final n = RegExp(r'\d+(?:\.\d+)?').firstMatch(input);
    return Rule(
      trigger,
      threshold: trigger == Trigger.large && n != null
          ? parseCents(n[0]!)
          : 100000,
    );
  }
}

class Run {
  const Run(
    this.trigger,
    this.entry,
    this.executed, {
    this.undone = false,
    this.detail = '',
  });
  // Preview only. Source content must stay out of the agenda storage.
  final String detail;
  final Trigger trigger;
  final Entry entry;
  final DateTime executed;
  final bool undone;
  Map<String, dynamic> toJson() => {
    'trigger': trigger.name,
    'entry': entry.toJson(),
    'executed': executed.toIso8601String(),
    'undone': undone,
  };
  factory Run.decode(Map<String, dynamic> value) => Run(
    Trigger.values.byName(value['trigger']),
    Entry.fromJson(value['entry']),
    DateTime.parse(value['executed']),
    undone: value['undone'],
  );
}

class Workflows {
  Workflows(this.rules, this.runs);
  final Map<Trigger, Rule> rules;
  final List<Run> runs;
  factory Workflows.load(Agenda agenda) => Workflows.decode(agenda.workflows);
  factory Workflows.decode(Map<String, dynamic> map) {
    try {
      final rules = <Trigger, Rule>{};
      final runs = <Run>[];
      final seen = <String>{};
      for (final v in (map['rules'] ?? const []) as List) {
        final rule = Rule.decode(v);
        if (rules.containsKey(rule.trigger)) {
          throw const FormatException('重复的自动化规则');
        }
        rules[rule.trigger] = rule;
      }
      for (final v in (map['runs'] ?? const []) as List) {
        final run = Run.decode(v);
        if (v['entry']['id'] == null ||
            run.entry.id.isEmpty ||
            !seen.add(run.entry.id)) {
          throw const FormatException('自动化执行记录编号异常');
        }
        runs.add(run);
      }
      return Workflows(rules, runs);
    } on TypeError {
      throw const FormatException('自动化配置格式错误');
    } on ArgumentError {
      throw const FormatException('自动化类型不支持');
    }
  }
  Map<String, dynamic> toJson() => {
    'rules': [for (final r in rules.values) r.toJson()],
    'runs': [for (final r in runs) r.toJson()],
  };
  Workflows put(Rule r) => Workflows({...rules, r.trigger: r}, runs);
  Workflows remove(Trigger t) => Workflows({...rules}..remove(t), runs);

  bool needsRecords({bool automatic = false}) => rules.values.any(
    (r) =>
        r.trigger.supportsRecords &&
        r.active &&
        r.records &&
        (!automatic || r.automatic),
  );

  bool needsCalendar({bool automatic = false}) => rules.values.any(
    (r) =>
        r.trigger.supportsCalendar &&
        r.active &&
        r.calendar &&
        (!automatic || r.automatic),
  );

  List<Run> preview(
    DateTime now,
    Book? book,
    Map<int, Inbox> accounts,
    List<Entry> existing, {
    Iterable<Memory> records = const [],
    List<OfficeEvent> meetings = const [],
    BuildFeed? builds,
  }) {
    final today = day(now);
    final keys = {...existing.map((e) => e.id), ...runs.map((e) => e.entry.id)};
    final results = <Run>[];
    void add(
      Trigger t,
      String source,
      DateTime target,
      String detail, {
      String prefix = '',
    }) {
      final r = rules[t];
      if (r == null || !r.active) return;
      final id = 'rule-${sha256.convert(utf8.encode('${t.name}:$source'))}';
      if (!keys.add(id)) return;
      results.add(
        Run(
          t,
          Entry(
            '$prefix${r.task}',
            target.isBefore(today) ? today : target,
            id: id,
          ),
          now,
          detail: detail,
        ),
      );
    }

    if (book != null) {
      final last = DateTime(today.year, today.month - 1);
      if (book.month(last).isNotEmpty) {
        add(
          Trigger.report,
          Book.key(last),
          today,
          monthlyReport(book, last, today).join(' · '),
        );
      }
      for (final b in book.items) {
        if (b.date.isAfter(today)) continue;
        if (-b.netCents >= (rules[Trigger.large]?.threshold ?? 100000) &&
            !b.date.isBefore(day(today, -30))) {
          add(
            Trigger.large,
            b.id,
            today,
            '${isoDay(b.date)} · ${b.note} · ¥${yuan(-b.netCents)}',
          );
        }
        if (b.voucher?.status == ClaimStatus.draft) {
          add(
            Trigger.invoice,
            b.voucher!.key,
            today,
            '${b.voucher!.merchant} · ${b.voucher!.number}',
          );
        }
      }
      for (final p in book.due(today)) {
        add(
          p.kind == FinanceKind.card ? Trigger.card : Trigger.renewal,
          '${p.id}:${isoDay(p.date)}',
          day(p.date, -1),
          '${p.name} · ${isoDay(p.date)} · ¥${yuan(p.outstanding)}',
        );
      }
    }
    if (rules[Trigger.build]?.remoteBuilds == true && builds != null) {
      for (final failure in builds.active(now)) {
        add(
          Trigger.build,
          'remote:${failure.id}',
          today,
          '${failure.project} · ${failure.target} · ${isoDay(failure.ended)} ${clockTime(failure.ended)}',
          prefix: '${failure.target} · ',
        );
      }
    }
    for (final e in meetings) {
      if (e.all || !e.busy) continue;
      final before = e.start.isAfter(now) && day(e.start) == today;
      final after = !e.end.isAfter(now) && day(e.end) == today;
      if (!before && !after) continue;
      final trigger = before ? Trigger.meeting : Trigger.minutes;
      if (rules[trigger]?.calendar != true) continue;
      final conflict = before && meetings.any(e.overlaps);
      add(
        trigger,
        'calendar:${meetingKey(e)}',
        today,
        '${e.period(today)} · ${e.title}${conflict ? " · 时间冲突" : ""}',
        prefix: '${clockTime(e.start)} · ${conflict ? "时间冲突 · " : ""}',
      );
    }
    for (final record in records) {
      if (!record.searchable) continue;
      final trigger = switch (record.subject) {
        Subject.passport => Trigger.passport,
        Subject.purchase || Subject.parcel => Trigger.parcel,
        _ => null,
      };
      if (trigger == null || rules[trigger]?.records != true) continue;
      for (final item in record.deadlines) {
        if (item.completed != null || item.alert.isAfter(today)) continue;
        final due = isoDay(item.due);
        final source = jsonEncode([
          'record',
          record.id,
          item.action.trim(),
          due,
        ]);
        add(
          trigger,
          source,
          today,
          '${record.subject.label} · ${item.action} · $due 到期',
        );
      }
    }
    for (final account in accounts.entries.where((e) => e.value.enabled)) {
      for (final m in account.value.messages.values) {
        if (m.replied) continue;
        final source = '${account.key}:${m.key}';
        final text = m.text;
        for (final (t, pattern) in [
          (Trigger.flight, '航班|机票|登机|flight|boarding'),
          (Trigger.hotel, '酒店|入住|hotel'),
          (Trigger.meeting, '会议邀请|会前|meeting invitation'),
          (Trigger.minutes, '会后|会议纪要|meeting minutes'),
          (Trigger.parcel, '快递|配送|已发货|物流|shipped|delivery'),
          (Trigger.build, '构建失败|编译失败|build failed|workflow failed'),
          (Trigger.passport, '护照到期|护照有效期|passport expir'),
        ]) {
          if (RegExp(pattern, caseSensitive: false).hasMatch(text)) {
            add(t, source, today, '${m.sender} · ${m.subject}');
          }
        }
      }
    }
    return results;
  }

  Future<void> execute(Agenda agenda, List<Run> selected) async {
    final known = {
      ...agenda.entries.map((e) => e.id),
      ...runs.map((e) => e.entry.id),
    };
    final accepted = selected
        .where((r) => rules[r.trigger]?.active == true && known.add(r.entry.id))
        .toList();
    if (accepted.isEmpty) return;
    final next = Workflows(rules, [...accepted, ...runs]);
    await agenda.replace([
      ...accepted.map((r) => r.entry),
      ...agenda.entries,
    ], automation: next.toJson());
  }

  Future<void> undo(Agenda agenda, Run run) async {
    final entry = agenda.entries.where((e) => e.id == run.entry.id).firstOrNull;
    if (run.undone ||
        entry == null ||
        entry.date != run.entry.date ||
        entry.title != run.entry.title ||
        entry.done) {
      throw const FormatException('事项已变更或删除，保留当前日程');
    }
    final next = Workflows(rules, [
      for (final r in runs)
        r.entry.id == entry.id
            ? Run(r.trigger, r.entry, r.executed, undone: true)
            : r,
    ]);
    await agenda.replace(
      agenda.entries.where((e) => e.id != entry.id).toList(),
      automation: next.toJson(),
    );
  }
}
