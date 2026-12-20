import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import 'statement.dart';
import 'review_filter.dart';
import 'reconciliation.dart';
import 'claims.dart';
import 'spending.dart';
import 'money_page.dart';
import 'money_plan.dart';
import 'portfolio_page.dart';
import 'household_page.dart';
import 'mail_progress.dart';
import 'gmail_page.dart';
import 'gmail_access.dart';
import 'office_calendar.dart' show officeSupported;
import 'mail_trip_page.dart';
import 'microsoft_access.dart';
import 'inbox_page.dart';
import 'mail_sync.dart';
import 'positions.dart';
import 'settlement.dart';
import 'documents.dart';
import 'mail_web.dart' if (dart.library.io) 'mail_scan.dart';
import 'workbook.dart';
import 'vault.dart';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'personal_storage.dart';
import 'versions_page.dart';
import 'sync_page.dart';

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
  final storage = personalPreferences();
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
    if (action == 'devices') {
      final result = await Navigator.push<Book>(
        context,
        MaterialPageRoute(
          builder: (_) => SyncPage(
            book: current,
            store: storage as PersonalStorage,
            vault: vault,
          ),
        ),
      );
      if (mounted && result != null) {
        ScaffoldMessenger.of(context).clearSnackBars();
        setState(() => book = result);
      }
      if (mounted) await refreshAfterSync();
      return;
    }
    if (action == 'versions') {
      final restored = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => VersionsPage(
            store: storage as PersonalStorage,
            slot: key,
            vault: vault,
          ),
        ),
      );
      if (restored == true && mounted) {
        ScaffoldMessenger.of(context).clearSnackBars();
        setState(() {
          book = null;
          locked = false;
          vault = null;
          failed = false;
        });
        await load();
      }
      return;
    }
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
      MailReview? source;
      late ImportPlan plan;
      if (action == 'sync') {
        try {
          for (final account in await mailAccounts()) {
            final status = account.progress;
            if (status == null) continue;
            final saved = recordedMail(current, status.plan);
            if (saved.rows.isNotEmpty || saved.positions.isNotEmpty) {
              await acknowledgeMail(account.id, saved);
              message(
                '已从待核对列表移除 ${saved.rows.length + saved.positions.length} 项已入账记录',
              );
            }
          }
        } catch (_) {
          message('暂时无法核对已入账记录，请检查同步状态');
        }
        if (!mounted) return;
        final pending = await Navigator.push<MailReview>(
          context,
          MaterialPageRoute(builder: (_) => const MailSettings()),
        );
        if (pending == null || !mounted) return;
        source = pending;
        plan = pending.plan;
      } else if (action == 'gmail') {
        final imported = await Navigator.push<ImportPlan>(
          context,
          MaterialPageRoute(builder: (_) => const GmailPage()),
        );
        if (imported == null || !mounted) return;
        plan = imported;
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
              ? ImportReview(
                  data: current,
                  plan: plan,
                  address: source?.address,
                  onIgnore: source == null
                      ? null
                      : (plan) => acknowledgeMail(source!.id, plan),
                )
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
      final previous = {for (final b in current.items) b.id: b};
      final attached = next.items.where((b) {
        final old = previous[b.id];
        return old != null &&
            (b.proofs.length > old.proofs.length ||
                b.voucher != null && old.voucher == null);
      }).length;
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
      if (source != null) {
        try {
          await acknowledgeMail(source.id, recordedMail(next, plan));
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
              merge == null
                  ? '已导入 $added 笔${attached > 0 ? " · 关联已有流水 $attached 笔" : ""}'
                  : '已合并 ${merge.added} 项',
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
  late final AppLifecycleListener lifecycle;
  Future<void> refreshAfterSync() async {
    if (storage is! PersonalStorage ||
        saving ||
        locked ||
        vault != null ||
        book == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => saving = true);
    try {
      final raw = await storage.getString(key);
      if (!mounted) return;
      if (raw != null && raw.startsWith(Vault.prefix)) {
        setState(() {
          book = null;
          locked = true;
        });
      } else {
        final latest = raw == null ? Book([], {}) : Book.decode(raw);
        setState(() => book = latest);
      }
    } catch (_) {
      if (mounted) message('账本刷新失败，请重新打开');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  DateTime month = day(DateTime.now());
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: refreshAfterSync);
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
      if (q == '邮箱后台同步' && supportsMailSync) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) transfer('sync');
        });
      } else if (section != null) {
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
    try {
      validateTrips(next.plans, next.vouchers.keys);
    } on FormatException catch (e) {
      message(e.message);
      return false;
    }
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

  Future<void> claims(int year) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Claims(data: book!, save: save, year: year),
      ),
    );
  }

  Future<void> refunds(Bill bill) async {
    final values = [...bill.refunds];
    String amount = '';
    String? error;
    final result = await showModalBottomSheet<List<Refund>>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final preview = bill.withRefunds(values);
          final now = day(DateTime.now());
          return SafeArea(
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
                  Text('退款记录', style: Theme.of(ctx).textTheme.titleLarge),
                  Text(
                    '原支出 ¥${yuan(-bill.cents)} · 可退 ¥${yuan(preview.remaining)}',
                  ),
                  for (final (i, r) in values.indexed)
                    ListTile(
                      title: Text(
                        '${r.arrived ? "已到账" : "待到账"} ¥${yuan(r.cents)}',
                      ),
                      subtitle: Text(isoDay(r.date)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!r.arrived)
                            IconButton(
                              tooltip: '确认到账',
                              icon: const Icon(LucideIcons.check),
                              onPressed: () => refresh(
                                () => values[i] = Refund(
                                  r.cents,
                                  now,
                                  arrived: true,
                                ),
                              ),
                            ),
                          IconButton(
                            tooltip: '撤销退款',
                            icon: const Icon(LucideIcons.undo2),
                            onPressed: () => refresh(() => values.removeAt(i)),
                          ),
                        ],
                      ),
                    ),
                  if (preview.remaining > 0) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: '新增退款金额（元）',
                        errorText: error,
                      ),
                      onChanged: (v) => amount = v,
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.check),
                    label: const Text('保存退款记录'),
                    onPressed: () {
                      try {
                        final next = [
                          ...values,
                          if (preview.remaining > 0 && amount.trim().isNotEmpty)
                            Refund(parseCents(amount), now),
                        ];
                        book!.refund(bill, next);
                        Navigator.pop(ctx, next);
                      } on FormatException catch (e) {
                        refresh(() => error = e.message);
                      }
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result != null && mounted) {
      await save(book!.refund(bill, result));
    }
  }

  Future<void> showProofs(Bill bill) async {
    final proof = await showModalBottomSheet<StatementProof>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(bill.note),
              subtitle: Text('${isoDay(bill.date)} · ¥${yuan(bill.cents)}'),
            ),
            for (final p in bill.proofs)
              ListTile(
                title: Text(p.note.isEmpty ? '关联流水' : p.note),
                subtitle: Text('${isoDay(p.date)} · ${p.reference ?? "无流水号"}'),
                trailing: IconButton(
                  tooltip: '解除流水关联',
                  icon: const Icon(LucideIcons.unlink),
                  onPressed: () => Navigator.pop(ctx, p),
                ),
              ),
          ],
        ),
      ),
    );
    if (!mounted || proof == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解除流水关联？'),
        content: Text('移除 ${proof.note} 的对账凭据，保留原交易和账户余额。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认解除'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await save(
      book!.copy(
        items: [
          for (final b in book!.items)
            b == bill ? b.withProofs([...b.proofs]..remove(proof)) : b,
        ],
      ),
    );
  }

  Future<void> edit({
    Bill? bill,
    bool budget = false,
    String query = '',
  }) async {
    if (bill != null && bill.proofs.isNotEmpty) return showProofs(bill);
    if (bill?.voucher != null) return claims(bill!.voucher!.date.year);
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
    if (bill != null && bill.refunds.isNotEmpty) {
      return refunds(bill);
    }
    final monthKey = Book.key(month);
    final result = await showModalBottomSheet<Bill>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => BillEditor(
        bill: bill,
        book: budget ? null : book,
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
      final removed = current.remove(bill);
      if (await save(removed) && mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: const Text('已删除记录'),
              action: SnackBarAction(
                label: '撤销',
                onPressed: () {
                  if (mounted && book == removed) save(current);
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
                if (officeSupported)
                  const PopupMenuItem(
                    value: 'gmail',
                    child: Text('Gmail 只读导入'),
                  ),
                if (supportsMailSync)
                  const PopupMenuItem(value: 'sync', child: Text('邮箱后台同步')),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'backup', child: Text('导出加密备份')),
                const PopupMenuItem(value: 'restore', child: Text('合并备份')),
                if (storage is PersonalStorage)
                  const PopupMenuItem(value: 'devices', child: Text('个人设备同步')),
                if (storage is PersonalStorage)
                  const PopupMenuItem(value: 'versions', child: Text('账本历史版本')),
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
                      ListTile(
                        leading: Icon(
                          LucideIcons.receipt,
                          color: colors.primary,
                        ),
                        title: const Text('发票与报销'),
                        subtitle: Text(
                          '${month.year} 年 · ${data.vouchers.values.where((b) => b.voucher!.date.year == month.year).length} 张发票',
                        ),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving ? null : () => claims(month.year),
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
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('消费分析'),
                        subtitle: const Text('近六个月 · 异常扣款 · 订阅变化'),
                        leading: Icon(
                          LucideIcons.chartLine,
                          color: colors.primary,
                        ),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving
                            ? null
                            : () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => SpendingPage(
                                    data: data,
                                    month: month,
                                    save: save,
                                  ),
                                ),
                              ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('多币种与目标'),
                        leading: Icon(LucideIcons.coins, color: colors.primary),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving
                            ? null
                            : () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => MoneyPage(
                                    data: data.plans,
                                    month: month,
                                    save: (plans) =>
                                        save(book!.copy(plans: plans)),
                                  ),
                                ),
                              ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('持仓与贷款'),
                        leading: Icon(
                          LucideIcons.landmark,
                          color: colors.primary,
                        ),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving
                            ? null
                            : () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PortfolioPage(
                                    data: data.contracts,
                                    save: (contracts) =>
                                        save(book!.copy(contracts: contracts)),
                                  ),
                                ),
                              ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('家庭预算'),
                        leading: Icon(LucideIcons.users, color: colors.primary),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: saving
                            ? null
                            : () => Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => HouseholdPage(
                                    data: data,
                                    month: month,
                                    save: save,
                                    store: storage is PersonalStorage
                                        ? storage as PersonalStorage
                                        : null,
                                    vault: vault,
                                    onShared: (next) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .clearSnackBars();
                                        setState(() => book = next);
                                      }
                                    },
                                  ),
                                ),
                              ),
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
                          leading:
                              bill.cents < 0 &&
                                  bill.voucher == null &&
                                  !data.linked(bill.id) &&
                                  !bill.date.isAfter(day(DateTime.now()))
                              ? IconButton(
                                  tooltip: '退款记录',
                                  icon: const Icon(LucideIcons.receipt),
                                  onPressed: saving
                                      ? null
                                      : () => refunds(bill),
                                )
                              : null,
                          onTap: saving ? null : () => edit(bill: bill),
                          title: Text(
                            bill.note.isEmpty ? bill.category : bill.note,
                          ),
                          subtitle: Text(
                            '${label(bill.date)} · ${bill.category}${bill.proofs.isEmpty ? "" : " · 已对账"}${bill.voucher != null
                                ? " · 发票 ${bill.voucher!.status.label}"
                                : data.linked(bill.id)
                                ? data.paymentsByBill[bill.id]!.transfer
                                      ? ' · 已关联转账'
                                      : ' · 已关联续费'
                                : bill.refunds.isEmpty
                                ? ''
                                : bill.refunds.any((r) => !r.arrived)
                                ? ' · 退款待到账'
                                : ' · 已退款'}',
                          ),
                          trailing: Text(
                            '${bill.cents > 0 ? '+' : ''}${yuan(bill.netCents)}',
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
    this.book,
  });
  final Book? book;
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
  late String? accountId = widget.bill?.accountId;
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

  void done(int cents) {
    final result = Bill(
      date,
      category,
      cents,
      note.text.trim(),
      id: widget.bill?.id,
      reference: widget.bill?.reference,
      accountId: accountId,
    );
    try {
      if (!widget.budget && widget.book != null) {
        if (cents == 0) {
          widget.book!.remove(result);
        } else {
          widget.book!.put(result);
        }
      }
      Navigator.pop(context, result);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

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
            if (widget.book?.positions.any(
                  (p) => p.kind == FinanceKind.asset,
                ) ??
                false)
              DropdownButtonFormField<String>(
                initialValue: accountId ?? '',
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: incoming ? '收款账户' : '付款账户',
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('账外或已更新余额')),
                  for (final p in widget.book!.positions.where(
                    (p) => p.kind == FinanceKind.asset,
                  ))
                    DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        '${p.name} · ¥${yuan(p.cents)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  accountId = v == '' ? null : v;
                  error = null;
                }),
              ),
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
