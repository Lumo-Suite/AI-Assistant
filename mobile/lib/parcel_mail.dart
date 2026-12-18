import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'agenda.dart';
import 'inbox.dart';
import 'knowledge.dart';
import 'life_history.dart';

class ParcelUpdate {
  ParcelUpdate._(this.number, this.event, this.id);
  final String number, id;
  final Activity event;

  static const stages = [
    ActivityKind.ship,
    ActivityKind.transit,
    ActivityKind.dispatch,
    ActivityKind.delivered,
  ];
  static const states = {
    '已发货': ActivityKind.ship,
    'shipped': ActivityKind.ship,
    '运输中': ActivityKind.transit,
    'in transit': ActivityKind.transit,
    '派送中': ActivityKind.dispatch,
    'out for delivery': ActivityKind.dispatch,
    '已签收': ActivityKind.delivered,
    'delivered': ActivityKind.delivered,
  };
  factory ParcelUpdate.parse(
    String mailbox,
    InboxMessage message,
    String body,
  ) {
    final numbers = <String>{};
    final statuses = <ActivityKind>{};
    final field = RegExp(
      r'^(运单号|快递单号|物流单号|tracking (?:number|no\.?|id)|物流状态|配送状态|快递状态|shipment status|delivery status|status)\s*[:：]\s*(.*)$',
      caseSensitive: false,
    );
    for (final line in const LineSplitter().convert(body)) {
      final m = field.firstMatch(line.trim());
      if (m == null) continue;
      final raw = m[2]!.trim();
      if (m[1]!.toLowerCase().endsWith('status') || m[1]!.endsWith('状态')) {
        final stage = states[raw.toLowerCase()];
        if (stage == null) throw const FormatException('物流状态不明确，请手动登记');
        statuses.add(stage);
      } else {
        if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9-]{5,39}$').hasMatch(raw) ||
            !raw.contains(RegExp('[0-9]'))) {
          throw const FormatException('请手动核对运单号');
        }
        numbers.add(raw.toUpperCase());
      }
    }
    if (numbers.length != 1 || statuses.length != 1 || message.sent == null) {
      throw const FormatException('需要唯一运单号、物流状态和邮件日期，请手动核对');
    }
    final number = numbers.single;
    final key = sha256.convert(
      utf8.encode(
        jsonEncode(['parcel-v1', mailbox.trim().toLowerCase(), number]),
      ),
    );
    return ParcelUpdate._(
      number,
      Activity(
        statuses.single,
        day(message.sent!.toLocal()),
        '邮件 · ${message.key} · 运单 $number',
      ),
      'parcel-$key',
    );
  }

  Memory merge(Memory? old) {
    if (old == null) {
      return Memory(
        id: id,
        subject: Subject.parcel,
        title: '快递 · ${number.substring(number.length - 4)}',
        body: '运单号 $number',
        date: event.date,
        allowed: false,
        activities: [event],
      );
    }
    if (old.id != id || old.subject != Subject.parcel || old.archived) {
      throw const FormatException('原档案已变更，请在管理记忆中核对');
    }
    for (final row in old.activities) {
      if (!stages.contains(row.kind)) continue;
      if (row.kind == event.kind && row.date == event.date ||
          row.detail == event.detail) {
        throw const FormatException('这条物流通知已登记');
      }
      if (row.date.isAfter(event.date) ||
          stages.indexOf(row.kind) > stages.indexOf(event.kind) ||
          row.kind == ActivityKind.delivered) {
        throw const FormatException('与已有物流进度冲突，请手动核对');
      }
    }
    return old.change(activities: [...old.activities, event]);
  }
}
