import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'personal_storage.dart';

import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'agenda.dart';
import 'family_tasks.dart';
import 'inbox.dart';
import 'itinerary_page.dart';
import 'itinerary.dart';
import 'knowledge.dart';
import 'ledger.dart' show Book, passwordDialog;
import 'mail_sync.dart';
import 'memory_editor.dart';
import 'memory_store.dart';
import 'office.dart';
import 'web_import.dart';
import 'vault.dart';

bool get supportsLibrary =>
    !kIsWeb &&
    [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ].contains(defaultTargetPlatform);

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.entries,
    this.initial = '',
    this.store,
  });
  final List<Entry> entries;
  final String initial;
  final MemoryStore? store;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> with WidgetsBindingObserver {
  late final store = widget.store ?? DeviceMemoryStore();
  late final input = TextEditingController(text: widget.initial);
  List<Memory> memories = [];
  Book? book;
  Map<int, ({String address, Inbox box})> mail = {};
  bool manage = false, busy = false;
  Origin? origin;
  DateTimeRange? range;
  String? error;
  int generation = 0;
  ModalRoute<dynamic>? protectedDetail;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    syncChanged.addListener(lock);
    reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    syncChanged.removeListener(lock);
    input.dispose();
    super.dispose();
  }

  void lock() {
    if (!mounted) return;
    final sheet = protectedDetail;
    protectedDetail = null;
    if (sheet != null && sheet.isActive) sheet.navigator?.removeRoute(sheet);
    setState(() {
      generation++;
      busy = false;
      mail = {};
      book = null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      lock();
    }
  }

  Future<void> reload() async {
    final id = ++generation;
    setState(() {
      busy = true;
      error = null;
      memories = [];
    });
    try {
      final rows = await store.read();
      if (mounted && id == generation) setState(() => memories = rows);
    } catch (_) {
      if (mounted && id == generation) setState(() => error = '资料读取失败，原始记录已保留');
    } finally {
      if (mounted && id == generation) setState(() => busy = false);
    }
  }

  Future<void> toggle() async {
    if (book != null) {
      lock();
      return;
    }
    final id = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final raw = await personalPreferences().getString('personal.ledger.v1');
      if (!mounted || id != generation) return;
      Book data;
      if (raw != null && raw.startsWith(Vault.prefix)) {
        final pass = await passwordDialog(context, '临时解锁账本与邮件检索');
        if (!mounted || id != generation || pass == null) return;
        data = (await Vault.open(raw, pass)).$2;
      } else {
        data = raw == null ? Book([], {}) : Book.decode(raw);
      }
      var accounts = <MailAccount>[];
      var mailUnavailable = false;
      if (supportsMailSync) {
        try {
          accounts = await mailAccounts();
        } catch (_) {
          mailUnavailable = true;
        }
      }
      if (!mounted || id != generation) return;
      setState(() {
        book = data;
        mail = {
          for (final a in accounts)
            if (a.progress != null &&
                !a.progress!.paused &&
                a.progress!.inbox.enabled)
              a.id: (address: a.progress!.login.$2, box: a.progress!.inbox),
        };
        if (mailUnavailable || accounts.any((a) => a.progress == null)) {
          error = '部分邮箱暂时无法访问';
        }
      });
    } catch (_) {
      if (mounted && id == generation) {
        setState(() => error = '无法读取受保护资料，请检查密码和设备存储');
      }
    } finally {
      if (mounted && id == generation) setState(() => busy = false);
    }
  }

  Future<void> importSource(String kind) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (kind != 'file' && kind != 'private') {
        final seed = await Navigator.push<Memory>(
          context,
          MaterialPageRoute(
            builder: (_) => WebImport(notion: kind == 'notion', store: store),
          ),
        );
        if (seed != null && mounted) await review(seed: seed);
        if (kind == 'notion' && mounted) await reload();
        return;
      }
      final result = await FilePicker.pickFiles(type: FileType.any);
      if (result.isEmpty || !mounted) return;
      final file = result.single;
      if ((await file.length() ?? 0) > maxFileSize) {
        throw const FormatException('文件超过 10 MB');
      }
      final bytes = await file.readAsBytes();
      final seed = kind == 'private'
          ? privateOriginal(bytes)
          : await importFile(file.name, bytes);
      if (!mounted) return;
      if (memories.any((m) => m.digest == seed.digest)) {
        throw const FormatException('原件已存在，请在管理记忆中查看');
      }
      await review(seed: seed, bytes: bytes);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '导入失败，请检查文件与权限');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([Memory? m]) => review(record: m);

  Future<void> review({Memory? record, Memory? seed, Uint8List? bytes}) async {
    final files = store is FileMemoryStore ? store as FileMemoryStore : null;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MemoryEditor(
          record: record,
          seed: seed,
          files: files,
          save: bytes == null
              ? store.write
              : (_, next) => files!.attach(next!, bytes),
        ),
      ),
    );
    if (saved == true && seed != null && mounted) {
      setState(() {
        manage = true;
        input.clear();
      });
    }
    if (mounted) await reload();
  }

  Future<void> period() async {
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
      initialDateRange: range,
    );
    if (value != null && mounted) setState(() => range = value);
  }

  Iterable<Citation> get contents => library(
    memories: memories,
    entries: widget.entries,
    book: book,
    mail: mail,
  );
  Future<void> show(Citation c) async {
    if (c.memory != null) {
      await reload();
      if (!mounted) return;
    }
    final live = contents
        .where(
          (v) => v.origin == c.origin && v.id == c.id && v.account == c.account,
        )
        .firstOrNull;
    if (live == null) {
      setState(() => error = '来源已删除或不可访问');
      return;
    }
    final m = live.memory;
    final protected =
        live.account != null ||
        live.origin == Origin.finance ||
        m == null && live.origin == Origin.travel;
    final guard = generation;
    String? original, readError;
    bool reading = false;
    final update = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          if (protected) {
            if (guard != generation) return const SizedBox.shrink();
            protectedDetail = ModalRoute.of(ctx);
          }
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(live.title, style: Theme.of(ctx).textTheme.titleLarge),
                  if (live.date != null) Text(isoDay(live.date!)),
                  SelectableText(live.source),
                  const Divider(height: 24),
                  SelectableText(original ?? live.body),
                  if (live.account != null || m != null)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.plane),
                      label: const Text('核对行程订单'),
                      onPressed: () {
                        final drafts = OrderDraft.parseAll(
                          '${live.title}\n${original ?? live.body}',
                          '${live.source} · ${live.title}',
                        );
                        Navigator.pop(ctx);
                        Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ItineraryPage(
                              draft: drafts.first,
                              additional: drafts.skip(1).toList(),
                            ),
                          ),
                        );
                      },
                    ),
                  if (readError != null) Text(readError!),
                  if (live.account != null && original == null)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.mailOpen),
                      label: Text(reading ? '正在读取' : '查看邮件原文'),
                      onPressed: reading
                          ? null
                          : () async {
                              refresh(() {
                                reading = true;
                                readError = null;
                              });
                              try {
                                final text = await originalMail(
                                  live.account!,
                                  live.id,
                                );
                                if (ctx.mounted && guard == generation) {
                                  refresh(() => original = text);
                                }
                              } catch (_) {
                                if (ctx.mounted && guard == generation) {
                                  refresh(
                                    () => readError = '原文暂不可用，请检查授权、邮件大小或同步状态',
                                  );
                                }
                              } finally {
                                if (ctx.mounted && guard == generation) {
                                  refresh(() => reading = false);
                                }
                              }
                            },
                    ),
                  if (m?.link != null)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.externalLink),
                      label: const Text('打开来源网页'),
                      onPressed: () async {
                        try {
                          if (await launchUrl(
                            m!.link!,
                            mode: LaunchMode.externalApplication,
                          )) {
                            return;
                          }
                        } catch (_) {}
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('无法打开来源网址')),
                          );
                        }
                      },
                    ),
                  if (m != null)
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, true),
                      icon: const Icon(LucideIcons.pencil),
                      label: const Text('编辑记忆'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (protected) protectedDetail = null;
    if (update == true && mounted && m != null) await edit(m);
  }

  @override
  Widget build(BuildContext context) {
    final query = LibraryQuery(
      input.text,
      origin: origin,
      start: range?.start,
      end: range?.end,
    );
    final results = manage ? <Citation>[] : query.search(contents);
    final owned = manage
        ? memories
              .where(
                (m) =>
                    '${m.subject.label} ${m.title} ${m.body} ${m.reason} ${m.source}'
                        .toLowerCase()
                        .contains(input.text.trim().toLowerCase()),
              )
              .toList()
        : <Memory>[];
    final length = manage ? owned.length : results.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('记忆与资料'),
        actions: [
          if (manage)
            IconButton(
              tooltip: '家庭分工',
              icon: const Icon(LucideIcons.users),
              onPressed: busy
                  ? null
                  : () async {
                      final record = await Navigator.push<Memory>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FamilyTasks(records: memories),
                        ),
                      );
                      if (mounted && record != null) await edit(record);
                    },
            ),
          if (!manage)
            IconButton(
              icon: Icon(
                book == null ? LucideIcons.lock : LucideIcons.lockOpen,
              ),
              tooltip: book == null ? '纳入账本与邮件' : '移除账本与邮件',
              onPressed: busy ? null : toggle,
            ),
          PopupMenuButton<String>(
            tooltip: '导入资料',
            icon: const Icon(LucideIcons.import),
            enabled: !busy,
            onSelected: importSource,
            itemBuilder: (_) => [
              if (store is FileMemoryStore)
                const PopupMenuItem(value: 'file', child: Text('本地文件')),
              if (store is FileMemoryStore)
                const PopupMenuItem(
                  value: 'private',
                  child: Text('加密原件 · 图片或 PDF'),
                ),
              const PopupMenuItem(value: 'web', child: Text('网页')),
              const PopupMenuItem(value: 'notion', child: Text('Notion 页面')),
            ],
          ),
          IconButton(
            tooltip: '添加记忆',
            onPressed: busy ? null : () => edit(),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: RefreshIndicator(
              onRefresh: reload,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('检索资料')),
                            ButtonSegment(value: true, label: Text('管理记忆')),
                          ],
                          showSelectedIcon: false,
                          selected: {manage},
                          onSelectionChanged: (v) => setState(() {
                            manage = v.single;
                            input.clear();
                          }),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: input,
                          onChanged: (_) => setState(() {}),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(LucideIcons.search),
                            hintText: '搜索关键词或问题',
                            suffixIcon: input.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除搜索',
                                    icon: const Icon(LucideIcons.x),
                                    onPressed: () => setState(input.clear),
                                  ),
                          ),
                        ),
                        if (!manage) ...[
                          Row(
                            children: [
                              Expanded(
                                child: PopupMenuButton<Origin>(
                                  tooltip: '来源筛选',
                                  onSelected: (v) => setState(() => origin = v),
                                  itemBuilder: (_) => [
                                    for (final o in Origin.values)
                                      CheckedPopupMenuItem(
                                        value: o,
                                        checked: origin == o,
                                        child: Text(o.label),
                                      ),
                                  ],
                                  child: ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(origin?.label ?? '全部来源'),
                                    trailing: const Icon(
                                      LucideIcons.chevronDown,
                                    ),
                                  ),
                                ),
                              ),
                              if (origin != null)
                                IconButton(
                                  tooltip: '清除来源',
                                  onPressed: () =>
                                      setState(() => origin = null),
                                  icon: const Icon(LucideIcons.x),
                                ),
                              IconButton(
                                tooltip: '日期范围',
                                onPressed: period,
                                icon: const Icon(LucideIcons.calendarDays),
                              ),
                            ],
                          ),
                          if (range != null)
                            InputChip(
                              label: Text(
                                '${isoDay(range!.start)} 至 ${isoDay(range!.end)}',
                              ),
                              onDeleted: () => setState(() => range = null),
                            ),
                          if (book != null) Text('已纳入账本和 ${mail.length} 个邮箱'),
                        ],
                        if (busy) const LinearProgressIndicator(),
                        if (error != null)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(error!),
                            trailing: IconButton(
                              tooltip: '刷新',
                              icon: const Icon(LucideIcons.refreshCw),
                              onPressed: reload,
                            ),
                          ),
                        if (length == 0 && !busy)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: Text('暂无匹配资料')),
                          ),
                      ],
                    );
                  }
                  if (manage) {
                    final m = owned[index - 1];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(m.title),
                      subtitle: Text(
                        '${m.subject.label} · ${isoDay(m.date)} · ${m.archived
                            ? "已归档"
                            : m.allowed
                            ? "允许引用"
                            : "禁止引用"}',
                      ),
                      trailing: const Icon(LucideIcons.pencil),
                      onTap: () => edit(m),
                    );
                  }
                  final c = results[index - 1];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => show(c),
                    title: Text(
                      c.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${c.origin.label} · ${c.date == null ? "日期未知" : isoDay(c.date!)} · ${c.source}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
