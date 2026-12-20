part of 'ledger.dart';

class MailSummary extends StatelessWidget {
  const MailSummary({super.key, required this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: syncChanged,
    builder: (_, value, child) => FutureBuilder(
      future: mailAccounts(),
      builder: (_, state) {
        final accounts = state.data ?? const <MailAccount>[];
        if (accounts.isEmpty && !state.hasError) return const SizedBox.shrink();
        final count = accounts.fold(0, (n, a) => n + (a.progress?.count ?? 0));
        final failures = accounts
            .where((a) => a.progress?.failed ?? true)
            .length;
        return ListTile(
          leading: const Icon(LucideIcons.mail),
          title: Text(state.hasError ? '同步状态读取失败' : '邮箱账单 · 待核对 $count 项'),
          subtitle: failures > 0 ? Text('$failures 个邮箱需要检查') : null,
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
  List<MailAccount> accounts = [];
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
      final p = await mailAccounts();
      if (mounted && revision == current) {
        setState(() {
          accounts = p;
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
    } on DuplicateMailbox {
      error = '该邮箱已添加，可直接更新授权';
    } catch (_) {
      error = '操作未完成，请检查设备存储、后台刷新权限、网络与邮箱授权码';
    }
    await refresh();
    if (mounted) setState(() => busy = false);
  }

  Future<void> renew(int id, MailProgress p) async {
    if (p.login.$1 == microsoftImapHost) {
      await signIn(id: id, existing: p.login.$2);
      return;
    }
    if (p.googleOAuth) {
      await signIn(google: true, id: id, existing: p.login.$2);
      return;
    }
    String password = '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('更新邮箱授权'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.login.$2),
                Text('${p.login.$1} · TLS 993'),
                const SizedBox(height: 12),
                TextField(
                  autofocus: true,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: '新应用专用密码或授权码'),
                  onChanged: (v) => update(() => password = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.check),
              onPressed: password.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, password),
              label: const Text('验证并更新'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || value == null) return;
    await run(() async {
      try {
        await renewMailAccess(value, id: id);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('邮箱授权已更新')));
        }
      } catch (_) {
        error = '授权未更新，原有记录已保留。请检查授权码和网络后重试。';
      }
    });
  }

  Future<void> clear(MailAccount account, {required bool disconnect}) async {
    final p = account.progress;
    final plan = p?.plan;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(disconnect ? '移除这个邮箱？' : '清空待核对记录？'),
        content: Text(
          '${p?.accountLabel ?? "无法读取的账户 #${account.id}"}\n${disconnect ? "移除本机授权并" : ""}清除${p == null ? "全部" : p.count}项待核对记录和提示。已入账明细和邮箱原件保持不变。',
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
    await run(
      () => disconnect
          ? disconnectMail(account.id)
          : acknowledgeMail(account.id, plan!),
    );
  }

  Future<void> signIn({bool google = false, int? id, String? existing}) async {
    final service = google ? 'Google' : 'Microsoft';
    if (!google && microsoftClientId.isEmpty) {
      setState(() => error = '此版本未配置 Microsoft 应用 ID，无法打开登录页');
      return;
    }
    String address = existing ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(google ? 'Gmail 后台同步' : 'Outlook / Microsoft 365'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (existing != null)
                  Text(existing)
                else
                  TextField(
                    autofocus: true,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: '邮箱地址'),
                    onChanged: (v) => update(() => address = v.trim()),
                  ),
                const SizedBox(height: 12),
                Text(
                  google
                      ? 'Google IMAP 权限包括读取、撰写、发送和永久删除全部邮件。助理仅以只读方式同步。移除账户后，仍需在 Google 账户中撤销应用授权。'
                      : '向 Microsoft 申请 IMAP 访问及离线授权，用于只读同步。移除账户会删除本机授权和缓存。',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              icon: const Icon(LucideIcons.logIn),
              label: Text('登录 $service'),
              onPressed:
                  RegExp(r'^[^@\s\x00-\x1f]+@[^@\s\x00-\x1f]+$')
                      .hasMatch(address)
                  ? () => Navigator.pop(ctx, true)
                  : null,
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async {
      try {
        final grant = google
            ? await authorizeGmailSync(address)
            : (await authorizeMicrosoft(address: address)).encode();
        if (!mounted) return;
        if (id == null) {
          await connectMail((
            google ? gmailHost : microsoftImapHost,
            address,
            grant,
          ), googleOAuth: google);
        } else {
          await renewMailAccess(grant, id: id, googleOAuth: google);
        }
      } on DuplicateMailbox {
        rethrow;
      } catch (_) {
        error = '$service 登录未完成，请核对账户、应用配置、授权及 IMAP 设置';
      }
    });
  }

  Future<void> add() async {
    final login = await mailboxDialog(context, background: true);
    if (!mounted || login == null) return;
    await run(() async {
      await connectMail(login);
    });
  }

  Future<void> toggleInbox(int id, MailProgress p, bool enabled) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? '开启统一收件箱？' : '关闭统一收件箱？'),
        content: Text(
          enabled
              ? '${p.accountLabel} 将只读检查最近 50 封邮件，按批读取小邮件正文，发件人、主题、日期、摘要和草稿将加密保存在本机。'
              : '将清除该邮箱的本机摘要、回复草稿、跟进标记、邮件行程规则与核对历史。已保存的行程、账单队列和邮箱原件保持不变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(enabled ? '开启' : '关闭并清除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async {
      await setInboxEnabled(id, enabled);
      if (enabled && !p.paused) await syncMail(force: true, id: id);
    });
  }

  Future<void> toggleTrips(int id, MailProgress p, bool enabled) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? '提取机票和酒店订单？' : '关闭邮件行程？'),
        content: Text(
          enabled
              ? '${p.accountLabel} 将在同步时检查最近 50 封中的小邮件。结构化订单和发件地址会加密保存在本机，默认逐条核对。'
              : '将清除该邮箱的行程预览、处理历史和自动加入授权。已保存的行程会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(enabled ? '开启' : '关闭并清除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async {
      await setTripRule(id, enabled);
      if (enabled) await syncMail(force: true, id: id);
    });
  }

  Widget accountRow(MailAccount account) {
    final id = account.id;
    final p = account.progress;
    if (p == null) {
      return ListTile(
        title: const Text('无法读取邮箱授权'),
        subtitle: Text('账户 #$id'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '重试',
              icon: const Icon(LucideIcons.refreshCw),
              onPressed: busy ? null : refresh,
            ),
            IconButton(
              tooltip: '移除无法读取的邮箱',
              icon: const Icon(LucideIcons.trash2),
              onPressed: busy ? null : () => clear(account, disconnect: true),
            ),
          ],
        ),
      );
    }
    final time = p.lastSuccess;
    final status = p.paused
        ? '已暂停'
        : p.failed
        ? '同步失败'
        : p.count >= pendingLimit
        ? '待核对已满'
        : p.more
        ? '仍有邮件待检查'
        : '同步中';
    return Column(
      key: ValueKey(id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(p.login.$2),
          subtitle: Text(
            [
              '${p.paused || p.failed || p.more || p.count >= pendingLimit ? status : "已开启"} · 待核对 ${p.count} 项',
              if (time != null)
                '上次成功 ${DateTime.fromMillisecondsSinceEpoch(time).toString().substring(0, 16)}',
              if (p.googleOAuth) 'Google 登录',
              p.login.$1,
            ].join('\n'),
          ),
          value: !p.paused,
          onChanged: busy
              ? null
              : (enabled) => run(() async {
                  await setMailPaused(id, !enabled);
                  if (enabled) await syncMail(force: true, id: id);
                }),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('统一收件箱'),
          value: p.inbox.enabled,
          onChanged: busy ? null : (v) => toggleInbox(id, p, v),
        ),
        if (p.inbox.enabled)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('提取邮件行程'),
            value: p.trips.enabled,
            onChanged: busy || p.paused && !p.trips.enabled
                ? null
                : (v) => toggleTrips(id, p, v),
          ),
        if (p.inbox.enabled && p.trips.enabled)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(LucideIcons.ticketsPlane),
            title: Text('邮件行程 · 待核对 ${p.trips.count} 项'),
            subtitle: Text(
              p.trips.full
                  ? '行程队列已满'
                  : '自动加入 · 机酒 ${p.trips.senders.length} 个地址${p.trips.railEnabled ? " · 火车票 ${p.trips.railSenders.length} 个地址" : ""}',
            ),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: busy || p.paused
                ? null
                : () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MailTripPage(account: id),
                    ),
                  ),
          ),
        if (p.failed && !p.paused)
          Text(
            '请检查网络或更新邮箱授权',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: busy || p.count == 0
                    ? null
                    : () => Navigator.pop<MailReview>(context, (
                        id: id,
                        address: p.accountLabel,
                        plan: p.plan,
                      )),
                icon: const Icon(LucideIcons.listChecks),
                label: const Text('核对账单'),
              ),
            ),
            IconButton(
              tooltip: '立即同步',
              onPressed:
                  busy ||
                      p.paused ||
                      p.count >= pendingLimit && !p.inbox.enabled
                  ? null
                  : () => run(() async {
                      await syncMail(force: true, id: id);
                    }),
              icon: const Icon(LucideIcons.refreshCw),
            ),
            PopupMenuButton<String>(
              tooltip: '管理邮箱',
              enabled: !busy,
              onSelected: (action) async {
                if (action == 'renew') {
                  await renew(id, p);
                } else if (action == 'google') {
                  await signIn(google: true, id: id, existing: p.login.$2);
                } else {
                  await clear(account, disconnect: action == 'remove');
                }
              },
              itemBuilder: (_) => [
                if (!p.paused)
                  const PopupMenuItem(value: 'renew', child: Text('更新授权')),
                if (!p.paused && p.login.$1 == gmailHost && !p.googleOAuth)
                  const PopupMenuItem(
                    value: 'google',
                    child: Text('改用 Google 登录'),
                  ),
                if (p.count > 0 || p.warnings.isNotEmpty)
                  const PopupMenuItem(
                    value: 'clear',
                    child: Text('清空待核对记录和提示'),
                  ),
                const PopupMenuItem(value: 'remove', child: Text('移除邮箱')),
              ],
            ),
          ],
        ),
        if (p.warnings.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('同步提示 · ${p.warnings.length}'),
            children: [
              for (final warning in p.warnings.reversed)
                ListTile(title: Text(warning)),
            ],
          ),
        const SizedBox(height: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('邮箱后台同步')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                if (busy || loading) const LinearProgressIndicator(),
                if (unreadable)
                  ListTile(
                    title: const Text('读取失败'),
                    trailing: IconButton(
                      onPressed: refresh,
                      tooltip: '重试',
                      icon: const Icon(LucideIcons.refreshCw),
                    ),
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (!unreadable && !loading) ...[
                  if (accounts.any((a) => a.progress?.inbox.enabled == true))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(LucideIcons.inbox),
                      title: const Text('查看统一收件箱'),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: busy
                          ? null
                          : () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => InboxPage(accounts: accounts),
                              ),
                            ),
                    ),
                  Text(
                    '邮箱 ${accounts.length} 个 · 每 30 分钟申请刷新',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final account in accounts) ...[
                    const Divider(height: 24),
                    accountRow(account),
                  ],
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: busy ? null : add,
                    icon: const Icon(LucideIcons.plus),
                    label: const Text('添加邮箱'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => signIn(google: true),
                    icon: const Icon(LucideIcons.logIn),
                    label: const Text('Gmail · Google 登录'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => signIn(),
                    icon: const Icon(LucideIcons.logIn),
                    label: const Text('Outlook / Microsoft 365'),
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
