import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'ledger_data.dart';

String annualCsv(Book data, int year) {
  String safe(String value) {
    final s = value.replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
    return RegExp(r'^[=+@-]').hasMatch(s) ? "'$s" : s;
  }

  final csv = const ListToCsvConverter().convert([
    [
      '类型',
      '交易日期',
      '分类',
      '人民币金额',
      '摘要',
      '票号',
      '开票日期',
      '销售方',
      '项目',
      '报销状态',
      '扣除资料（自填，待核实）',
    ],
    for (final b in data.items)
      if (b.cents > 0 && b.date.year == year || b.voucher?.date.year == year)
        [
          b.cents > 0 ? '收入' : '发票',
          isoDay(b.date),
          safe(b.category),
          yuan(b.cents.abs()),
          safe(b.note),
          b.voucher == null ? '' : "'${safe(b.voucher!.number)}",
          if (b.voucher != null) isoDay(b.voucher!.date) else '',
          safe(b.voucher?.merchant ?? ''),
          safe(b.voucher?.project ?? ''),
          b.voucher?.status.label ?? '',
          safe(b.voucher?.deduction ?? ''),
        ],
  ]);
  return '\ufeff$csv';
}

class Claims extends StatefulWidget {
  const Claims({
    super.key,
    required this.data,
    required this.save,
    required this.year,
  });
  final Book data;
  final Future<bool> Function(Book) save;
  final int year;
  @override
  State<Claims> createState() => _ClaimsState();
}

class _ClaimsState extends State<Claims> {
  late Book data = widget.data;
  late int year = widget.year;
  ClaimStatus? filter;
  String search = '';
  bool busy = false;
  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> persist(Book next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (await widget.save(next) && mounted) setState(() => data = next);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('导出 $year 年收入与发票？'),
        content: const Text('文件包含全年明细、票号、项目和报销状态，CSV 未加密。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            icon: const Icon(LucideIcons.download),
            onPressed: () => Navigator.pop(ctx, true),
            label: const Text('导出'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    try {
      final file = await FilePicker.saveFile(
        fileName: 'finance-$year.csv',
        bytes: Uint8List.fromList(utf8.encode(annualCsv(data, year))),
      );
      if (file != null || kIsWeb) message(kIsWeb ? '已请求下载' : '已导出年度清单');
    } catch (_) {
      message('导出失败，请检查保存位置');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit(Bill bill) async {
    final v = bill.voucher!;
    var project = v.project, status = v.status, deduction = v.deduction;
    final next = await showModalBottomSheet<Book>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              18,
              0,
              18,
              MediaQuery.viewInsetsOf(ctx).bottom + 18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(v.merchant, style: Theme.of(ctx).textTheme.titleLarge),
                SelectableText('票号 ${v.number}'),
                Text('开票 ${isoDay(v.date)} · ¥${yuan(-bill.cents)}'),
                Text('支出 ${isoDay(bill.date)} · ${bill.note}'),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: project,
                  decoration: const InputDecoration(labelText: '报销项目'),
                  maxLength: 100,
                  onChanged: (s) => project = s,
                ),
                DropdownButtonFormField<ClaimStatus>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: '报销状态'),
                  items: [
                    for (final s in ClaimStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (s) => refresh(() => status = s!),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: deduction,
                  decoration: const InputDecoration(labelText: '扣除资料备注（选填）'),
                  maxLength: 180,
                  onChanged: (s) => deduction = s,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(
                    ctx,
                    data.attach(
                      bill,
                      v.update(project, status, deduction: deduction),
                    ),
                  ),
                  icon: const Icon(LucideIcons.check),
                  label: const Text('保存报销记录'),
                ),
                TextButton.icon(
                  icon: const Icon(LucideIcons.unlink),
                  label: const Text('解除发票关联'),
                  onPressed: () async {
                    final remove = await showDialog<bool>(
                      context: ctx,
                      builder: (dialog) => AlertDialog(
                        title: const Text('解除发票关联？'),
                        content: const Text('将移除票号和报销状态，保留原支出。'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialog, true),
                            child: const Text('确认解除'),
                          ),
                        ],
                      ),
                    );
                    if (remove == true && ctx.mounted) {
                      Navigator.pop(ctx, data.attach(bill, null));
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (next != null && mounted) await persist(next);
  }

  @override
  Widget build(BuildContext context) {
    final invoices = data.vouchers.values.where((b) {
      final v = b.voucher!;
      return v.date.year == year &&
          (filter == null || v.status == filter) &&
          '${v.number} ${v.merchant} ${v.project} ${b.note} ${v.deduction}'
              .toLowerCase()
              .contains(search);
    }).toList()..sort((a, b) => b.voucher!.date.compareTo(a.voucher!.date));
    final total = invoices.fold(0, (n, b) => n - b.cents);
    final paid = invoices
        .where((b) => b.voucher!.status == ClaimStatus.paid)
        .fold(0, (n, b) => n - b.cents);
    return Scaffold(
      appBar: AppBar(
        title: const Text('发票与报销'),
        actions: [
          IconButton(
            tooltip: '年度收入与发票 CSV',
            onPressed: busy ? null : export,
            icon: const Icon(LucideIcons.download),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
              itemCount: invoices.length + 1,
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (busy) const LinearProgressIndicator(),
                      Row(
                        children: [
                          IconButton(
                            tooltip: '上一年',
                            onPressed: () => setState(() => year--),
                            icon: const Icon(LucideIcons.chevronLeft),
                          ),
                          Expanded(
                            child: Text('$year 年', textAlign: TextAlign.center),
                          ),
                          IconButton(
                            tooltip: '下一年',
                            onPressed: () => setState(() => year++),
                            icon: const Icon(LucideIcons.chevronRight),
                          ),
                        ],
                      ),
                      TextField(
                        decoration: const InputDecoration(
                          hintText: '项目、票号、商户',
                          prefixIcon: Icon(LucideIcons.search),
                        ),
                        onChanged: (v) =>
                            setState(() => search = v.trim().toLowerCase()),
                      ),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final s in <ClaimStatus?>[
                            null,
                            ...ClaimStatus.values,
                          ])
                            ChoiceChip(
                              label: Text(s?.label ?? '全部'),
                              selected: s == filter,
                              onSelected: (_) => setState(() => filter = s),
                              showCheckmark: false,
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${invoices.length} 张 · ¥${yuan(total)}',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text('已回款 ¥${yuan(paid)}'),
                      const Divider(),
                      if (invoices.isEmpty) const Center(child: Text('暂无匹配发票')),
                    ],
                  );
                }
                final bill = invoices[index - 1], v = bill.voucher!;
                return ListTile(
                  onTap: busy ? null : () => edit(bill),
                  title: Text(v.project.isEmpty ? v.merchant : v.project),
                  subtitle: Text(
                    '${isoDay(v.date)} · ${v.status.label}\n${v.number}',
                  ),
                  trailing: Text('¥${yuan(-bill.cents)}'),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
