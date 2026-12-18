import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

DateTime day(DateTime d, [int offset = 0]) =>
    DateTime(d.year, d.month, d.day + offset);
String label(DateTime d) => '${d.month}月${d.day}日';
String relativeDay(DateTime d, DateTime today) {
  if (d == today) return '今天';
  if (d == day(today, 1)) return '明天';
  if (d == day(today, 2)) return '后天';
  return d.year == today.year ? label(d) : '${d.year}年${label(d)}';
}

enum Scope {
  all('全部'),
  open('待办'),
  late('逾期'),
  finished('已完成');

  const Scope(this.title);
  final String title;
  bool includes(Entry e, DateTime today) => switch (this) {
    all => true,
    open => !e.done,
    late => !e.done && e.date.isBefore(today),
    finished => e.done,
  };
}

final datePrefix = RegExp(r'^(今天|明天|后天|下周[一二三四五六日天])\s*');
DateTime? recognize(String text, DateTime now) {
  final m = datePrefix.firstMatch(text.trim());
  if (m == null) return null;
  final token = m[1]!;
  final n = ['今天', '明天', '后天'].indexOf(token);
  return day(
    now,
    n >= 0
        ? n
        : 8 - now.weekday + '一二三四五六日'.indexOf(token[2].replaceFirst('天', '日')),
  );
}

// Prefer explicit list items in AI replies, omitting prose around the list.
List<String> taskLines(String text) {
  final marker = RegExp(
    r'^(?:[-*+•]\s+|\d{1,3}[、)）]\s*|\d{1,3}\.(?!\d)\s*|\[[ xX]\]\s*)',
  );
  final marked = <String>[], plain = <String>[];
  bool fenced = false, hasList = false;
  for (var line in const LineSplitter().convert(text)) {
    line = line.trim();
    if (line.startsWith('```') || line.startsWith('~~~')) {
      fenced = !fenced;
      continue;
    }
    if (fenced || line.isEmpty || RegExp(r'^#{1,6}\s').hasMatch(line)) continue;
    final isItem = marker.hasMatch(line);
    if (isItem) hasList = true;
    if (isItem) {
      line = line.replaceFirst(RegExp(r'^(?:[-*+•]\s+|\d{1,3}[、)）.]\s*)'), '');
    }
    if (RegExp(r'^\[[xX]\]').hasMatch(line)) continue;
    line = line.replaceFirst(RegExp(r'^\[ \]\s*'), '').trim();
    if (line.isNotEmpty) (isItem ? marked : plain).add(line);
  }
  return (hasList ? marked : plain).toSet().toList();
}

List<Entry> planLines(
  Iterable<String> lines,
  DateTime today,
  DateTime fallback,
) {
  final seen = <(DateTime, String)>{};
  final result = <Entry>[];
  for (final line in lines) {
    final parsed = recognize(line, today);
    final date = parsed ?? fallback;
    final title = parsed == null
        ? line
        : line
              .replaceFirst(datePrefix, '')
              .replaceFirst(RegExp(r'^[：:，,]\s*'), '');
    if (title.isNotEmpty && seen.add((date, title))) {
      result.add(Entry(title, date));
    }
  }
  return result;
}

class Entry {
  Entry(this.title, this.date, {this.done = false, String? id})
    : id = id ?? const Uuid().v4();
  final String id, title;
  final DateTime date;
  final bool done;
  Entry reschedule(DateTime target) => Entry(title, target, id: id, done: done);
  Entry toggle() => Entry(title, date, id: id, done: !done);
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'date': date.toIso8601String(),
    'done': done,
  };
  factory Entry.fromJson(Map<String, dynamic> data) => Entry(
    data['title'],
    DateTime.parse(data['date']),
    id: data['id'],
    done: data['done'],
  );
}

class Agenda {
  Agenda(this.preferences);
  final SharedPreferencesAsync preferences;
  static const key = 'agenda.v1';
  List<Entry> entries = [];
  Map<String, dynamic> workflows = const {};
  bool writing = false;
  Future<void> read() async {
    final raw = await preferences.getString(key);
    if (raw != null) {
      final decoded = jsonDecode(raw);
      workflows = decoded is List
          ? const {}
          : Map<String, dynamic>.from(decoded['workflows']);
      entries = (decoded is List ? decoded : decoded['entries'] as List)
          .map((e) => Entry.fromJson(e))
          .toList();
    }
  }

  Future<void> replace(
    List<Entry> next, {
    Map<String, dynamic>? automation,
  }) async {
    if (writing) throw StateError('日程正在保存');
    writing = true;
    try {
      final state = automation ?? workflows;
      await preferences.setString(
        key,
        jsonEncode(
          state.isEmpty ? next : {'entries': next, 'workflows': state},
        ),
      );
      entries = next;
      workflows = state;
    } finally {
      writing = false;
    }
  }
}

const templates = {
  '境外出行': [
    '核对护照有效期、签证和过境要求',
    '确认航班、行李额度和机场接送',
    '核对酒店入住时间与免费取消期限',
    '准备保险、支付方式和境外网络',
    '离线保存订单与紧急联系人',
  ],
  '邮件跟进': ['核对收件人和待回复问题', '确认附件与截止日期', '检查回复并安排后续跟进'],
  '项目交付': ['确认需求和验收范围', '检查代码改动与测试结果', '整理交付说明和回退方案'],
};
