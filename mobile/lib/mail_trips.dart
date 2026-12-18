import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:enough_mail/mime.dart';

import 'itinerary.dart';
import 'memory_store.dart';
import 'reservation_mail.dart';

enum TripDecision {
  review('待核对'),
  ready('等待加入'),
  writing('待复核写入'),
  added('已自动加入'),
  reviewed('已核对'),
  ignored('已忽略'),
  undone('已撤销');

  const TripDecision(this.label);
  final String label;
}

class MailTrip {
  MailTrip(
    this.draft,
    this.sender,
    this.message,
    this.decision, {
    this.recordId,
    this.revision,
  });
  final OrderDraft draft;
  final String sender, message;
  TripDecision decision;
  String? recordId, revision;
  String get locator => draft.fields['订单号']!.trim().toUpperCase();
  String get key {
    final values = {...draft.fields}..remove('来源');
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              sender,
              draft.kind.name,
              draft.state.name,
              values,
              draft.warning,
            ]),
          ),
        )
        .toString();
  }

  bool get pending => const {
    TripDecision.ready,
    TripDecision.review,
    TripDecision.writing,
  }.contains(decision);
  Leg? eligible(DateTime now) {
    if (draft.warning != null ||
        draft.state != LegState.booked ||
        locator.isEmpty ||
        draft.fields['名称']!.length > 200) {
      return null;
    }
    try {
      final leg = Leg(draft.kind, draft.state, {...draft.fields, '日程': '显示'});
      return leg.start.isAfter(now) ? leg : null;
    } on FormatException {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'kind': draft.kind.name,
    'state': draft.state.name,
    'fields': draft.fields,
    'warning': draft.warning,
    'sender': sender,
    'message': message,
    'decision': decision.name,
    'id': recordId,
    'rev': revision,
  };
  factory MailTrip.decode(Map<String, dynamic> data) => MailTrip(
    OrderDraft(
      LegKind.values.byName(data['kind']),
      LegState.values.byName(data['state']),
      Map<String, String>.from(data['fields']),
      warning: data['warning'],
    ),
    data['sender'],
    data['message'],
    TripDecision.values.byName(data['decision']),
    recordId: data['id'],
    revision: data['rev'],
  );
}

class MailTrips {
  bool enabled = false;
  bool railEnabled = false;
  final railSenders = <String>{};
  final senders = <String>{};
  final scanned = <String>{};
  final railScanned = <String>{};
  final rows = <String, MailTrip>{};
  bool full = false;
  bool retry = false;
  int get count => rows.values.where((r) => r.pending).length;
  MailTrips();
  factory MailTrips.decode(Map<String, dynamic>? data) {
    final q = MailTrips();
    if (data != null) {
      q.enabled = data['enabled'];
      q.railEnabled = data['railEnabled'] == true;
      if (q.railEnabled) {
        q.railSenders.addAll(List<String>.from(data['railSenders'] ?? []));
      }
      q.senders.addAll(List<String>.from(data['senders']));
      q.scanned.addAll(List<String>.from(data['scanned']));
      if (q.railEnabled) {
        q.railScanned.addAll(List<String>.from(data['railScanned'] ?? []));
      }
      q.full = data['full'] == true;
      q.retry = data['retry'] == true;
      for (final raw in data['rows']) {
        final item = MailTrip.decode(raw);
        q.rows[item.key] = item;
      }
    }
    return q;
  }
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    if (railEnabled) 'railEnabled': true,
    if (railEnabled) 'railSenders': railSenders.toList(),
    'senders': senders.toList(),
    'scanned': scanned.toList(),
    if (railEnabled) 'railScanned': railScanned.toList(),
    'rows': rows.values.toList(),
    'full': full,
    'retry': retry,
  };
  bool needs(String key) =>
      enabled &&
      !full &&
      (!scanned.contains(key) || railEnabled && !railScanned.contains(key));
  void clearHistory() {
    rows.removeWhere((_, r) => !r.pending);
    full = rows.length >= 200;
  }

  void setRail(bool value) {
    if (railEnabled == value) return;
    railEnabled = value;
    if (!value) {
      railScanned.clear();
      railSenders.clear();
      for (final item in rows.values) {
        if (item.draft.kind == LegKind.rail &&
            item.decision == TripDecision.ready) {
          item.decision = TripDecision.review;
        }
      }
    }
  }

  bool authorized(MailTrip item) => switch (item.draft.kind) {
    LegKind.rail => railEnabled && railSenders.contains(item.sender),
    LegKind.flight || LegKind.hotel => senders.contains(item.sender),
    _ => false,
  };
  void allow(String sender, bool value, {bool rail = false}) {
    if (sender.isEmpty) throw const FormatException('发件人地址不明确');
    if (rail && value && !railEnabled) throw const FormatException('火车票提取已关闭');
    final list = rail ? railSenders : senders;
    if (value) {
      list.add(sender);
    } else {
      list.remove(sender);
      for (final item in rows.values) {
        if (item.sender == sender &&
            (item.draft.kind == LegKind.rail) == rail &&
            item.decision == TripDecision.ready) {
          item.decision = TripDecision.review;
        }
      }
    }
  }

  void collect(MimeMessage mail, String account, String key, DateTime now) {
    if (!needs(key)) return;
    final sender = mail.from?.singleOrNull?.email.trim().toLowerCase() ?? '';
    final source = '邮件 · $account · $key · $sender';
    final drafts = structuredMailOrders(mail, source);
    // Consider the whole message before the queue limit can split an order.
    final reviewOrders = {
      for (final d in drafts)
        if (d.state != LegState.booked || d.warning != null)
          (d.kind, d.fields['订单号']!.trim().toUpperCase()),
    };
    for (final row in rows.values) {
      if (row.decision == TripDecision.ready &&
          reviewOrders.contains((row.draft.kind, row.locator))) {
        row.decision = TripDecision.review;
      }
    }
    for (final d in drafts) {
      if ((d.kind == LegKind.rail ? railScanned : scanned).contains(key)) {
        continue;
      }
      if (d.kind != LegKind.flight &&
          d.kind != LegKind.hotel &&
          !(d.kind == LegKind.rail && railEnabled)) {
        continue;
      }
      final item = MailTrip(d, sender, key, TripDecision.review);
      if (rows.containsKey(item.key)) continue;
      if (rows.length >= 200) {
        full = true;
        return;
      }
      final related = rows.values
          .where(
            (other) =>
                other.draft.kind == d.kind &&
                other.locator == item.locator &&
                (other.message != key ||
                    other.draft.fields['出发地'] == d.fields['出发地']),
          )
          .toList();
      for (final other in related) {
        if (other.decision == TripDecision.ready) {
          other.decision = TripDecision.review;
        }
      }
      if (related.isEmpty &&
          !reviewOrders.contains((d.kind, item.locator)) &&
          authorized(item) &&
          sender.isNotEmpty &&
          item.eligible(now) != null) {
        item.decision = TripDecision.ready;
      }
      rows[item.key] = item;
    }
    markScanned(key);
  }

  void markScanned(String key) {
    scanned.add(key);
    if (railEnabled) {
      railScanned.add(key);
      while (railScanned.length > 150) {
        railScanned.remove(railScanned.first);
      }
    }
    while (scanned.length > 150) {
      scanned.remove(scanned.first);
    }
  }

  // The mailbox and itinerary use different encrypted databases. Commit the
  // intended id and revision first so a crash cannot cause a second insert.
  Future<int> apply(
    MemoryStore store,
    Future<void> Function() checkpoint,
    DateTime now,
  ) async {
    if (!enabled ||
        !rows.values.any(
          (r) =>
              r.decision == TripDecision.ready ||
              r.decision == TripDecision.writing,
        )) {
      return 0;
    }
    final orders = (await store.read()).map(Reservation.decode).toList();
    var n = 0;
    for (final item in rows.values) {
      if (item.decision == TripDecision.writing) {
        item.decision =
            orders.any(
              (r) =>
                  r.record.id == item.recordId &&
                  r.record.revision == item.revision,
            )
            ? TripDecision.added
            : TripDecision.review;
        await checkpoint();
        continue;
      }
      if (item.decision != TripDecision.ready) continue;
      final leg = item.eligible(now);
      final matches = orders.where(
        (r) =>
            r.current.kind == item.draft.kind &&
            r.current['订单号'].toUpperCase() == item.locator,
      );
      if (leg == null ||
          !authorized(item) ||
          orders.any((order) {
            final existing = order.current;
            final conflict =
                existing.kind == leg.kind ||
                const {LegKind.flight, LegKind.rail}.contains(existing.kind) &&
                    const {LegKind.flight, LegKind.rail}.contains(leg.kind);
            return existing.state != LegState.cancelled &&
                conflict &&
                existing.start.isBefore(leg.end) &&
                leg.start.isBefore(existing.end);
          }) ||
          matches.any(
            (r) =>
                r.current['出发地'] == leg['出发地'] ||
                !rows.values.any(
                  (other) =>
                      other.message == item.message &&
                      other.recordId == r.record.id,
                ),
          )) {
        item.decision = TripDecision.review;
        await checkpoint();
        continue;
      }
      final row = Reservation.revise(leg, others: orders);
      item.decision = TripDecision.writing;
      item.recordId = row.id;
      item.revision = row.revision;
      await checkpoint();
      await store.write(null, row);
      orders.add(Reservation.decode(row));
      item.decision = TripDecision.added;
      await checkpoint();
      n++;
    }
    return n;
  }

  Future<Reservation?> undo(MailTrip item, MemoryStore store) async {
    if (item.decision != TripDecision.added || rows[item.key] != item) {
      throw const FormatException('订单状态已变化');
    }
    final record = (await store.read())
        .where((r) => r.id == item.recordId)
        .firstOrNull;
    if (record != null) {
      if (record.revision != item.revision) {
        throw const FormatException('行程已修改，保留当前记录');
      }
      await store.write(record, null);
    }
    item.decision = TripDecision.undone;
    return record == null ? null : Reservation.decode(record);
  }
}
