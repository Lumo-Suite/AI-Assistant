import 'agenda.dart';
import 'build_feed.dart';
import 'brief_calendar.dart';
import 'office_calendar.dart';
import 'inbox.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'ledger_data.dart';
import 'mail_sync.dart';
import 'vault.dart';
import 'workflows.dart';

const failureKey = 'assistant.rules.failures.v1';

Future<List<OfficeEvent>> calendarForRules(Agenda agenda) async {
  final ids = await agenda.preferences.getStringList(briefCalendarKey) ?? [];
  if (ids.isEmpty) return [];
  return briefEvents(ids, DateTime.now());
}

Future<List<String>> failures(Agenda agenda) async =>
    (await agenda.preferences.getStringList(failureKey)) ?? [];

Future<void> recordFailure(Agenda agenda, String reason) async {
  final recent = await failures(agenda);
  final line = '${DateTime.now().toString().substring(0, 16)} · $reason';
  if (recent.isEmpty || recent.first != line) {
    await agenda.preferences.setStringList(failureKey, [
      line,
      ...recent.take(19),
    ]);
  }
}

Future<int> autoRun(
  Agenda agenda, {
  required bool Function() ready,
  Future<List<MailAccount>> Function()? accounts,
  MemoryStore? records,
  BuildFeed? builds,
}) async {
  final rules = Workflows.load(agenda);
  if (!rules.rules.values.any((r) => r.active && r.automatic) || !ready()) {
    return 0;
  }
  final initial = agenda.entries;
  final initialRules = agenda.workflows;
  var failure = '财务数据暂不可用';
  try {
    final raw = await agenda.preferences.getString('personal.ledger.v1');
    if (raw?.startsWith(Vault.prefix) == true) return 0;
    final book = raw == null ? null : Book.decode(raw);
    failure = '邮箱摘要暂不可用';
    final boxes = <int, Inbox>{};
    if (accounts != null || supportsMailSync) {
      var unreadable = false;
      try {
        final mail = await (accounts ?? mailAccounts)();
        for (final a in mail) {
          final progress = a.progress;
          if (progress == null) {
            unreadable = true;
          } else if (!progress.paused && progress.inbox.enabled) {
            boxes[a.id] = progress.inbox;
          }
        }
      } catch (_) {
        unreadable = true;
      }
      if (unreadable) await recordFailure(agenda, failure);
    }
    failure = '档案提醒暂不可用';
    var reminders = const <Memory>[];
    if (rules.needsRecords(automatic: true)) {
      try {
        reminders = await (records ?? DeviceMemoryStore()).read();
      } catch (_) {
        await recordFailure(agenda, failure);
      }
    }
    var meetings = const <OfficeEvent>[];
    if (rules.needsCalendar(automatic: true)) {
      try {
        meetings = await calendarForRules(agenda);
      } catch (_) {
        await recordFailure(agenda, '简报日历暂不可用');
      }
    }
    if (agenda.writing ||
        !ready() ||
        agenda.entries != initial ||
        agenda.workflows != initialRules) {
      return 0;
    }
    final selected = rules
        .preview(
          DateTime.now(),
          book,
          boxes,
          initial,
          records: reminders,
          meetings: meetings,
          builds: builds,
        )
        .where((r) => rules.rules[r.trigger]!.automatic)
        .take(50)
        .toList();
    if (selected.isEmpty) return 0;
    failure = '账本状态复核失败';
    if (raw != await agenda.preferences.getString('personal.ledger.v1') ||
        agenda.writing ||
        !ready() ||
        agenda.entries != initial ||
        agenda.workflows != initialRules) {
      return 0;
    }
    failure = '日程写入失败';
    if (builds != null &&
        rules.rules[Trigger.build]?.remoteBuilds == true &&
        selected.any((r) => r.trigger == Trigger.build)) {
      final current = rules
          .preview(DateTime.now(), null, boxes, initial, builds: builds)
          .map((r) => r.entry.id)
          .toSet();
      selected.removeWhere(
        (r) => r.trigger == Trigger.build && !current.contains(r.entry.id),
      );
    }
    await rules.execute(agenda, selected);
    return selected.length;
  } catch (_) {
    try {
      await recordFailure(agenda, failure);
    } catch (_) {}
    return -1;
  }
}
