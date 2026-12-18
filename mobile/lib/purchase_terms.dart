import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'agenda.dart';
import 'knowledge.dart';
import 'life_history.dart';

List<Deadline> purchaseTerms(
  Activity source,
  String days,
  String months,
  bool inclusive,
) {
  if (source.kind != ActivityKind.buy &&
      source.kind != ActivityKind.delivered) {
    throw const FormatException('请选择购买或签收记录');
  }
  int parse(String value, int limit) {
    if (value.trim().isEmpty) return 0;
    final count = int.tryParse(value.trim(), radix: 10);
    if (count == null || count < 1 || count > limit) {
      throw FormatException('请输入 1 至 $limit 的整数');
    }
    return count;
  }

  final returns = parse(days, 3650);
  final warranty = parse(months, 600);
  final start = source.date;
  final end = DateTime(start.year, start.month + warranty + 1, 0);
  final expiry = DateTime(end.year, end.month, start.day.clamp(1, end.day));
  return [
    if (returns > 0)
      Deadline(
        '退换截止',
        day(start, returns - (inclusive ? 1 : 0)),
        lead: returns > 2 ? 2 : 0,
      ),
    if (warranty > 0) Deadline('保修到期', expiry, lead: 14),
  ];
}

Future<List<Deadline>?> reviewPurchaseTerms(
  BuildContext context,
  List<Activity> rows,
  List<Deadline> existing,
) {
  final bases =
      rows
          .where(
            (r) =>
                r.kind == ActivityKind.buy || r.kind == ActivityKind.delivered,
          )
          .toList()
        ..sort((a, b) => b.date.compareTo(a.date));
  var source = bases.first;
  var days = '', months = '';
  var inclusive = false;
  return showDialog<List<Deadline>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        var preview = <Deadline>[];
        String? issue;
        try {
          preview = purchaseTerms(source, days, months, inclusive);
          if (existing.any(
            (d) =>
                preview.any((p) => p.action == d.action && d.completed == null),
          )) {
            issue = '已有同类待办，请编辑原期限';
          } else if (existing.any(
            (d) => preview.any((p) => p.action == d.action && p.due == d.due),
          )) {
            issue = '同一期限已完成';
          } else if (preview.length + existing.length > 100) {
            issue = '每条资料最多 100 项提醒';
          }
        } on FormatException catch (e) {
          issue = e.message;
        }
        return AlertDialog(
          title: const Text('退换与保修'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<Activity>(
                initialValue: source,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '起算记录'),
                items: [
                  for (final v in bases)
                    DropdownMenuItem(
                      value: v,
                      child: Text(v.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => refresh(() => source = v!),
              ),
              TextField(
                decoration: const InputDecoration(labelText: '退换天数'),
                keyboardType: TextInputType.number,
                onChanged: (v) => refresh(() => days = v),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('起算日计入退换期'),
                value: inclusive,
                onChanged: (v) => refresh(() => inclusive = v!),
              ),
              TextField(
                decoration: const InputDecoration(labelText: '保修月数'),
                keyboardType: TextInputType.number,
                onChanged: (v) => refresh(() => months = v),
              ),
              const SizedBox(height: 12),
              for (final d in preview) Text('${d.action} · ${isoDay(d.due)}'),
              if (issue != null)
                Text(
                  issue,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.calendarPlus),
              label: const Text('添加期限'),
              onPressed: issue != null || preview.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, preview),
            ),
          ],
        );
      },
    ),
  );
}
