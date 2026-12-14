import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import 'statement.dart';
import 'mail_progress.dart';
import 'mail_sync.dart';
import 'positions.dart';
import 'settlement.dart';
import 'documents.dart';
import 'mail_web.dart' if (dart.library.io) 'mail_scan.dart';
import 'workbook.dart';
import 'vault.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ledger_data.dart';
export 'ledger_data.dart';

import 'actions.dart';
import 'agenda.dart';
import 'planner.dart';
part 'ledger_transfer.dart';
part 'mail_settings.dart';

class LedgerPage extends StatefulWidget {
  const LedgerPage({super.key, required this.query});
  final String query;
  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  final storage = SharedPreferencesAsync();
  static const key = 'personal.ledger.v1';
  Book? book;
  Vault? vault;
  bool locked = false;
  bool get supportsImage =>
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> manage([FinanceKind kind = FinanceKind.card]) async {
    if (saving || book == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Holdings(data: book!, save: save, initial: kind),
      ),
    );
  }

  Future<void> transfer(String action) async {
    final current = book!;
    if (saving) return;
    if (action == 'lock') {
      setState(() {
        book = null;
        vault = null;
        locked = true;
      });
      return;
    }
    setState(() => saving = true);
    try {
      if (action == 'protect' || action == 'backup') {
        final password = await passwordDialog(
          context,
          action == 'protect' ? '设置账本密码' : '设置备份密码',
          create: true,
        );
        if (password == null || !mounted) return;
        final newVault = await Vault.create(password);
        final data = await newVault.seal(current);
        if (!mounted) return;
        if (action == 'protect') {
          await storage.setString(key, data);
          if (mounted) setState(() => vault = newVault);
          message('已开启账本锁');
        } else {
          final path = await FilePicker.saveFile(
            fileName:
                'AI-Assistant-${DateTime.now().millisecondsSinceEpoch}.ledger',
            bytes: Uint8List.fromList(utf8.encode(data)),
          );
          if (path != null || kIsWeb) message(kIsWeb ? '已请求下载备份' : '已导出加密备份');
        }
        return;
      }
      BackupMerge? merge;
      late ImportPlan plan;
      if (action == 'sync') {
        final pending = await Navigator.push<ImportPlan>(
          context,
          MaterialPageRoute(builder: (_) => const MailSettings()),
        );
        if (pending == null || !mounted) return;
        plan = pending;
      } else if (action == 'mail') {
        final credentials = await mailboxDialog(context);
        if (credentials == null || !mounted) return;
        plan = await scanMailbox(
          credentials.$1,
          credentials.$2,
          credentials.$3,
        );
      } else if (action == 'paste') {
        String value = '';
        final input = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('粘贴账单文字'),
            content: TextField(
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              onChanged: (s) => value = s,
              decoration: const InputDecoration(
                hintText: '2026-12-15\n午餐 -28.50\n工资 +5000.00',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, value),
                child: const Text('核对'),
              ),
            ],
          ),
        );
        if (input == null || input.trim().isEmpty) return;
        plan = parseTimeline(input);
      } else {
        final image = action == 'image' || action == 'timeline';
        final result = await FilePicker.pickFiles(
          type: image ? FileType.image : FileType.any,
        );
        if (result.isEmpty || !mounted) return;
        final file = result.single;
        if ((await file.length() ?? 0) > 16 * 1024 * 1024) {
          message('请选择 16 MB 以内的文件');
          return;
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        if (bytes.isEmpty || bytes.length > 16 * 1024 * 1024) {
          message('请选择 16 MB 以内的有效文件');
          return;
        }
        if (action == 'document') {
          plan = await documentImport(bytes, file.name);
        } else if (image) {
          final text = await const MethodChannel('assistant/receipt')
              .invokeMethod<String>('read', bytes);
          if (!mounted) return;
          if (action == 'timeline') {
            plan = parseTimeline(text ?? '');
          } else {
            final found = receipt(text ?? '');
            if (found.cents == null) {
              message('未识别出金额，请选择单笔支付截图');
              return;
            }
            final bill = Bill(
              found.date ?? day(DateTime.now()),
              classify(found.note, found.incoming),
              found.incoming ? found.cents! : -found.cents!,
              found.note,
            );
            final edited = await showModalBottomSheet<Bill>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              showDragHandle: true,
              builder: (_) => BillEditor(
                date: bill.date,
                bill: bill,
                budget: false,
                limit: null,
                query: '',
                review: true,
              ),
            );
            if (edited == null || edited.cents == 0) return;
            plan = ImportPlan([edited], []);
          }
        } else if (action == 'restore') {
          final password = await passwordDialog(context, '输入备份密码');
          if (password == null || !mounted) return;
          final restored = (await Vault.open(utf8.decode(bytes), password)).$2;
          merge = BackupMerge(current, restored);
        } else {
          if (file.name.toLowerCase().endsWith('.xlsx')) {
            plan = await compute(workbook, bytes);
          } else {
            plan = parseStatement(utf8.decode(bytes));
          }
        }
      }
      if (merge == null &&
          plan.rows.isEmpty &&
          plan.positions.isEmpty &&
          plan.skipped.isEmpty) {
        message('没有找到交易记录');
        return;
      }
      if (!mounted) return;
      final next = await Navigator.push<Book>(
        context,
        MaterialPageRoute(
          builder: (_) => merge == null
              ? ImportReview(data: current, plan: plan)
              : BackupReview(merge: merge, locked: vault != null),
        ),
      );
      if (next == null || !mounted) return;
      final added =
          next.items.length -
          current.items.length +
          next.positions.length -
          current.positions.length;
      final previousMonth = month;
      try {
        await storage.setString(
          key,
          vault == null ? jsonEncode(next) : await vault!.seal(next),
        );
      } catch (_) {
        message('写入失败，账本未更新，请检查存储空间');
        return;
      }
      if (!mounted) return;
      setState(() {
        book = next;
        if (next.items.length > current.items.length) {
          month = next.items.first.date;
        }
      });
      if (action == 'sync') {
        try {
          final addedRows = next.items.take(
            next.items.length - current.items.length,
          );
          final addedCards = next.positions.skip(current.positions.length);
          await acknowledgeMail(
            ImportPlan(addedRows.toList(), [], addedCards.toList()),
          );
        } catch (_) {
          message('账本已保存，待核对列表更新失败，请重新检查');
          return;
        }
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              merge == null ? '已导入 $added 笔' : '已合并 ${merge.added} 项',
            ),
            action: action == 'sync'
                ? null
                : SnackBarAction(
                    label: '撤销',
                    onPressed: () async {
                      if (!mounted ||
                          book != next ||
                          saving ||
                          ModalRoute.of(context)?.isCurrent != true) {
                        return;
                      }
                      if (await save(current) && mounted) {
                        setState(() => month = previousMonth);
                      }
                    },
                  ),
          ),
        );
    } catch (e) {
      message(switch (action) {
        'mail' => '邮箱检查失败，请核对 IMAP、网络与应用专用密码',
        'document' =>
          e is FormatException ? e.message : '无法读取，请检查文件类型和 PDF 加密状态',
        'image' || 'timeline' => '无法识别图片，请换一张清晰截图',
        'restore' => '密码错误或备份已损坏',
        'csv' => '请检查 XLSX 工作表或 UTF-8 文本的表头和金额格式',
        _ => '操作失败，请检查存储空间',
      });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool failed = false, saving = false;
  DateTime month = day(DateTime.now());
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final json = await storage.getString(key);
      late Book loaded;
      if (json != null && json.startsWith(Vault.prefix)) {
        if (!mounted) return;
        if (!locked) {
          setState(() => locked = true);
          return;
        }
        setState(() => saving = true);
        final password = await passwordDialog(context, '解锁账本');
        if (password == null || !mounted) return;
        final decoded = await Vault.open(json, password);
        vault = decoded.$1;
        loaded = decoded.$2;
      } else {
        loaded = json == null ? Book([], {}) : Book.decode(json);
      }
      if (!mounted) return;
      setState(() => book = loaded);
      final q = widget.query;
      final section = RegExp('订阅|续费').hasMatch(q)
          ? FinanceKind.subscription
          : RegExp('信用卡|还款').hasMatch(q)
          ? FinanceKind.card
          : q.contains('资产')
          ? FinanceKind.asset
          : q.contains('负债')
          ? FinanceKind.debt
          : null;
      if (section != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) manage(section);
        });
      } else if (RegExp(r'\d').hasMatch(q)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) edit(budget: q.contains('预算'), query: q);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => failed = true);
        if (locked) message('密码错误或账本损坏');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<bool> save(Book next) async {
    if (saving) return false;
    setState(() => saving = true);
    try {
      await storage.setString(
        key,
        vault == null ? jsonEncode(next) : await vault!.seal(next),
      );
      if (mounted) setState(() => book = next);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('账目未保存，请重试')));
      }
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> edit({
    Bill? bill,
    bool budget = false,
    String query = '',
  }) async {
    final payment = book!.paymentsByBill[bill?.id];
    if (payment != null) {
      final next = await Navigator.push<Book>(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentHistory(data: book!, focus: payment),
        ),
      );
      if (mounted && next != null) await save(next);
      return;
    }
    final monthKey = Book.key(month);
    final result = await showModalBottomSheet<Bill>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => BillEditor(
        bill: bill,
        query: query,
        date: month,
        budget: budget,
        limit: book!.budgets[monthKey],
      ),
    );
    if (!mounted || result == null) return;
    final current = book!;
    if (budget) {
      final limits = {...current.budgets};
      if (result.cents == 0) {
        limits.remove(monthKey);
      } else {
        limits[monthKey] = result.cents;
      }
      await save(current.copy(budgets: limits));
    } else if (result.cents == 0 && bill != null) {
      if (await save(current.remove(bill)) && mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: const Text('已删除记录'),
              action: SnackBarAction(
                label: '撤销',
                onPressed: () {
                  if (mounted) save(book!.put(bill));
                },
              ),
            ),
          );
      }
    } else if (await save(current.put(result)) && mounted) {
      setState(() => month = result.date);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = book;
    final colors = Theme.of(context).colorScheme;
    final rows = data?.month(month) ?? <Bill>[];
    final total = Totals(rows);
    final limit = data?.budgets[Book.key(month)];
    final left = (limit ?? 0) - total.spent;
    void shift(int n) =>
        setState(() => month = DateTime(month.year, month.month + n));
    return Scaffold(
      appBar: AppBar(
        title: const Text('个人财务'),
        actions: [
          if (data != null)
            PopupMenuButton<String>(
              tooltip: '导入与备份',
              enabled: !saving,
              onSelected: transfer,
              itemBuilder: (_) => [
                if (supportsImage)
                  const PopupMenuItem(value: 'image', child: Text('截图记账')),
                if (supportsImage)
                  const PopupMenuItem(value: 'timeline', child: Text('多笔账单截图')),
                const PopupMenuItem(value: 'paste', child: Text('粘贴账单文字')),
                const PopupMenuItem(
                  value: 'csv',
                  child: Text('导入 Excel、CSV 或 TSV'),
                ),
                const PopupMenuItem(
                  value: 'document',
                  child: Text('导入 PDF、发票 XML 或 EML'),
                ),
                if (!kIsWeb)
                  const PopupMenuItem(value: 'mail', child: Text('从邮箱提取账单')),
                if (supportsMailSync)
                  const PopupMenuItem(value: 'sync', child: Text('邮箱后台同步')),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'backup', child: Text('导出加密备份')),
                const PopupMenuItem(value: 'restore', child: Text('合并备份')),
                PopupMenuItem(
                  value: vault == null ? 'protect' : 'lock',
                  child: Text(vault == null ? '开启账本锁' : '立即锁定'),
                ),
              ],
            ),
          IconButton(
            tooltip: '记一笔',
            onPressed: saving || data == null ? null : () => edit(),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      bottomNavigationBar: saving ? const LinearProgressIndicator() : null,
      body: data == null
          ? Center(
              child: locked
                  ? FilledButton.icon(
                      onPressed: saving ? null : load,
                      icon: const Icon(LucideIcons.lock),
                      label: const Text("解锁账本"),
                    )
                  : failed
                  ? TextButton(onPressed: load, child: const Text('读取失败，重试'))
                  : const CircularProgressIndicator(),
            )
          : SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: '上个月',
                            onPressed: month.year <= 2000 && month.month == 1
                                ? null
                                : () => shift(-1),
                            icon: const Icon(LucideIcons.chevronLeft),
                          ),
                          Expanded(
                            child: TextButton(
                              onPressed: () =>
                                  setState(() => month = day(DateTime.now())),
                              child: Text(
                                '${month.year}年${month.month}月',
                                style: const TextStyle(fontSize: 18),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '下个月',
                            onPressed: month.year >= 2200 && month.month == 12
                                ? null
                                : () => shift(1),
                            icon: const Icon(LucideIcons.chevronRight),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        leading: Icon(
                          LucideIcons.wallet,
                          color: colors.primary,
                        ),
                        title: const Text('账单与资产'),
                        subtitle: Text(
                          '信用卡 · 订阅 · 净资产 ¥${yuan(data.netWorth)}',
                        ),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving ? null : () => manage(),
                      ),
                      if (data.due(DateTime.now()).isNotEmpty)
                        ListTile(
                          leading: Icon(
                            LucideIcons.calendarClock,
                            color: colors.error,
                          ),
                          title: Text(
                            '逾期或七天内到期 · ${data.due(DateTime.now()).length} 项',
                          ),
                          onTap: saving
                              ? null
                              : () =>
                                    manage(data.due(DateTime.now()).first.kind),
                        ),
                      if (supportsMailSync)
                        MailSummary(
                          onTap: saving ? null : () => transfer('sync'),
                        ),
                      const Divider(),
                      const Text('本月结余（元）'),
                      Text(
                        yuan(total.net),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: total.net < 0
                                  ? colors.error
                                  : colors.primary,
                            ),
                      ),
                      Wrap(
                        spacing: 24,
                        children: [
                          Text('收入  ${yuan(total.received)}'),
                          Text('支出  ${yuan(total.spent)}'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        title: Text(
                          limit == null ? '设置月预算' : '预算  ¥${yuan(limit)}',
                        ),
                        subtitle: limit == null
                            ? null
                            : Text(
                                left < 0
                                    ? '已超支 ¥${yuan(-left)}'
                                    : '剩余 ¥${yuan(left)}',
                                style: TextStyle(
                                  color: left < 0
                                      ? colors.error
                                      : colors.primary,
                                ),
                              ),
                        trailing: const Icon(LucideIcons.pencil, size: 18),
                        onTap: saving ? null : () => edit(budget: true),
                      ),
                      if (limit != null)
                        LinearProgressIndicator(
                          value: (total.spent / limit).clamp(0, 1),
                          color: left < 0 ? colors.error : colors.primary,
                        ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: saving ? null : () => edit(),
                        icon: const Icon(LucideIcons.plus),
                        label: const Text('记一笔'),
                      ),
                      if (rows.isNotEmpty)
                        ExpansionTile(
                          key: ValueKey(Book.key(month)),
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 10),
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          leading: Icon(
                            LucideIcons.chartColumn,
                            color: colors.primary,
                            size: 20,
                          ),
                          title: const Text('月度分析'),
                          children: [
                            for (final line in monthlyReport(
                              data,
                              month,
                              DateTime.now(),
                            ))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Text(line),
                              ),
                          ],
                        ),
                      if (total.categories.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        Text(
                          '支出分类',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        for (final pair in total.categories.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Text(pair.key),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: pair.value / total.spent,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(yuan(pair.value)),
                              ],
                            ),
                          ),
                      ],
                      const Divider(height: 32),
                      Text(
                        '收支明细 · ${rows.length}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final bill in rows)
                        ListTile(
                          onTap: saving ? null : () => edit(bill: bill),
                          title: Text(
                            bill.note.isEmpty ? bill.category : bill.note,
                          ),
                          subtitle: Text(
                            '${label(bill.date)} · ${bill.category}${data.linked(bill.id) ? ' · 已关联续费' : ''}',
                          ),
                          trailing: Text(
                            '${bill.cents > 0 ? '+' : ''}${yuan(bill.cents)}',
                            style: TextStyle(
                              color: bill.cents > 0 ? colors.primary : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class BillEditor extends StatefulWidget {
  const BillEditor({
    super.key,
    required this.date,
    required this.bill,
    required this.budget,
    required this.limit,
    required this.query,
    this.review = false,
  });
  final bool review;
  final DateTime date;
  final Bill? bill;
  final bool budget;
  final int? limit;
  final String query;
  @override
  State<BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends State<BillEditor> {
  final amount = TextEditingController(), note = TextEditingController();
  late bool incoming;
  late String category;
  late DateTime date;
  String? error;
  @override
  void initState() {
    super.initState();
    final bill = widget.bill, q = widget.query;
    date = bill?.date ?? widget.date;
    incoming = bill == null ? RegExp('工资|收入|奖金').hasMatch(q) : bill.cents > 0;
    category =
        bill?.category ??
        (incoming
            ? '工资'
            : RegExp('打车|公交|地铁').hasMatch(q)
            ? '交通'
            : RegExp('餐|吃|咖啡').hasMatch(q)
            ? '餐饮'
            : '其他');
    final n = widget.budget ? widget.limit : bill?.cents.abs();
    final price = RegExp(r'(\d+(?:\.\d+)?)\s*元').firstMatch(q);
    amount.text = price?[1] ?? (n == null ? '' : yuan(n));
    note.text =
        bill?.note ??
        (price == null ? q : q.replaceFirst(price[0]!, '').trim());
  }

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  void done(int cents) => Navigator.pop(
    context,
    Bill(date, category, cents, note.text.trim(), id: widget.bill?.id),
  );
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        0,
        18,
        MediaQuery.viewInsetsOf(context).bottom + 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.review
                      ? '核对截图金额与日期'
                      : widget.budget
                      ? '${Book.key(date)} 月预算'
                      : widget.bill == null
                      ? '记一笔'
                      : '修改记录',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (!widget.review &&
                  (widget.bill != null ||
                      widget.budget && widget.limit != null))
                IconButton(
                  tooltip: '删除',
                  onPressed: () => done(0),
                  icon: const Icon(LucideIcons.trash2),
                ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(LucideIcons.x),
              ),
            ],
          ),
          if (!widget.budget)
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('支出')),
                ButtonSegment(value: true, label: Text('收入')),
              ],
              selected: {incoming},
              onSelectionChanged: (v) => setState(() {
                incoming = v.first;
                category = incoming ? income.first : expense.first;
              }),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: '金额（元）', errorText: error),
          ),
          if (!widget.budget) ...[
            Wrap(
              spacing: 6,
              children: [
                for (final option in incoming ? income : expense)
                  ChoiceChip(
                    label: Text(option),
                    showCheckmark: false,
                    selected: category == option,
                    onSelected: (_) => setState(() => category = option),
                  ),
              ],
            ),
            TextField(
              controller: note,
              decoration: const InputDecoration(labelText: '备注'),
            ),
            TextButton.icon(
              icon: const Icon(LucideIcons.calendarDays),
              label: Text(isoDay(date)),
              onPressed: () async {
                final d = await chooseDay(context, date);
                if (d != null && mounted) setState(() => date = d);
              },
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () {
              try {
                final cents = parseCents(amount.text);
                done(widget.budget || incoming ? cents : -cents);
              } on FormatException catch (e) {
                setState(() => error = e.message);
              }
            },
            icon: const Icon(LucideIcons.check),
            label: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}
