part of 'ledger.dart';

class MailSummary extends StatelessWidget {
  const MailSummary({super.key, required this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: syncChanged,
    builder: (_, value, child) => FutureBuilder(
      future: mailStatus(),
      builder: (_, state) {
        final p = state.data;
        if (p == null && !state.hasError) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(LucideIcons.mail),
          title: Text(p == null ? '同步状态读取失败' : '邮箱账单 · 待核对 ${p.count} 项'),
          subtitle: p?.failed == true ? const Text('上次同步失败') : null,
          trailing: const Icon(LucideIcons.chevronRight, size: 18),
          onTap: onTap,
        );
      },
    ),
  );
}

class MailSettings extends StatefulWidget {
  const MailSettings({super.key});
  @override
  State<MailSettings> createState() => _MailSettingsState();
}

class _MailSettingsState extends State<MailSettings> {
  MailProgress? progress;
  bool busy = false, unreadable = false, loading = true;
  String? error;
  int revision = 0;
  @override
  void initState() {
    super.initState();
    syncChanged.addListener(refresh);
    refresh();
  }

  @override
  void dispose() {
    syncChanged.removeListener(refresh);
    super.dispose();
  }

  Future<void> refresh() async {
    final current = ++revision;
    try {
      final p = await mailStatus();
      if (mounted && revision == current) {
        setState(() {
          progress = p;
          unreadable = false;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted && revision == current) {
        setState(() {
          unreadable = true;
          loading = false;
        });
      }
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (_) {
      error = '操作未完成，请检查设备存储、后台刷新权限、网络与邮箱授权码';
    }
    await refresh();
    if (mounted) setState(() => busy = false);
  }

  Future<void> clear({required bool disconnect}) async {
    final plan = progress?.plan;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(disconnect ? '关闭邮箱同步？' : '清空待核对记录？'),
        content: Text(
          '${disconnect ? '移除本机授权并' : ''}清除待核对记录（${progress?.count ?? 0} 项）和提示。已入账明细和邮箱原件不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await run(disconnect ? disconnectMail : () => acknowledgeMail(plan!));
  }

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final time = p?.lastSuccess;
    final enabled = p != null || unreadable;
    return Scaffold(
      appBar: AppBar(title: const Text('邮箱后台同步')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(p?.login.$2 ?? '自动同步账单'),
                  subtitle: const Text('每 30 分钟申请刷新 · 执行时间由系统安排'),
                  value: enabled,
                  onChanged: busy || loading
                      ? null
                      : (on) async {
                          if (!on) return clear(disconnect: true);
                          final login = await mailboxDialog(
                            context,
                            background: true,
                          );
                          if (login != null && mounted) {
                            await run(() => connectMail(login));
                          }
                        },
                ),
                if (busy || loading) const LinearProgressIndicator(),
                if (unreadable)
                  ListTile(
                    title: const Text('本机授权读取失败'),
                    trailing: IconButton(
                      tooltip: '重试',
                      icon: const Icon(LucideIcons.refreshCw),
                      onPressed: refresh,
                    ),
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (p != null && !unreadable) ...[
                  const Divider(),
                  if (time != null)
                    Text(
                      '上次成功 · ${DateTime.fromMillisecondsSinceEpoch(time).toString().substring(0, 16)}',
                    ),
                  if (p.failed)
                    Text(
                      '同步失败，请检查网络和邮箱授权。将自动重试。',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (p.count >= 500)
                    const Text('待核对记录已达上限，处理后继续同步')
                  else if (p.more)
                    const Text('仍有邮件待检查'),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: busy || p.count >= 500
                          ? null
                          : () => run(() async {
                              await syncMail(force: true);
                            }),
                      icon: const Icon(LucideIcons.refreshCw),
                      label: const Text('立即同步'),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: busy || p.count == 0
                        ? null
                        : () => Navigator.pop(context, p.plan),
                    icon: const Icon(LucideIcons.listChecks),
                    label: Text('核对账单 · ${p.count} 项'),
                  ),
                  if (p.warnings.isNotEmpty)
                    ExpansionTile(
                      title: Text('同步提示 · ${p.warnings.length}'),
                      children: [
                        for (final warning in p.warnings.reversed)
                          ListTile(title: Text(warning)),
                      ],
                    ),
                  if (p.count > 0 || p.warnings.isNotEmpty)
                    TextButton.icon(
                      onPressed: busy ? null : () => clear(disconnect: false),
                      icon: const Icon(LucideIcons.trash2),
                      label: const Text('清空待核对记录和提示'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
