import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'gmail_import.dart';

class GmailPage extends StatefulWidget {
  const GmailPage({super.key, this.login = gmailLogin});
  final Future<GmailImport> Function() login;
  @override
  State<GmailPage> createState() => _GmailPageState();
}

class _GmailPageState extends State<GmailPage> {
  GmailImport? session;
  String? address, error;
  bool busy = false;
  List<GmailItem>? items;
  final selected = <String>{};
  late final AppLifecycleListener life;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(
      onHide: () {
        if (session != null && mounted) setState(clear);
      },
    );
  }

  void clear() {
    session?.close();
    session = null;
    address = null;
    error = null;
    items = null;
    selected.clear();
  }

  @override
  void dispose() {
    life.dispose();
    clear();
    super.dispose();
  }

  Future<void> run() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (session == null) {
        final client = await widget.login();
        if (!mounted ||
            [
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
            ].contains(WidgetsBinding.instance.lifecycleState)) {
          client.close();
          return;
        }
        session = client;
        final name = await client.profile();
        if (session == client) address = name;
      } else if (items == null) {
        items = await session!.candidates();
      } else {
        final plan = await session!.read(selected);
        if (mounted && session != null) {
          clear();
          Navigator.pop(context, plan);
        }
      }
    } catch (e) {
      final expired = session?.closed == true;
      if (expired || address == null) clear();
      error = expired
          ? 'Gmail 授权已失效，请重新登录'
          : address == null
          ? '登录未完成，请检查 Google 授权和应用配置'
          : '读取失败，请核对网络、邮件大小和授权后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Gmail 只读导入'),
      actions: [
        if (session != null)
          IconButton(
            icon: const Icon(LucideIcons.logOut),
            tooltip: '断开本次连接',
            onPressed: busy ? null : () => setState(clear),
          ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              if (address == null) ...[
                const Text('申请 Gmail 邮件只读权限。本次仅在设备上处理，关闭连接后不保留访问令牌。'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(LucideIcons.externalLink),
                    label: const Text('管理 Google 授权'),
                    onPressed: busy
                        ? null
                        : () async {
                            try {
                              if (await launchUrl(
                                Uri.parse(
                                  'https://myaccount.google.com/connections',
                                ),
                                mode: LaunchMode.externalApplication,
                              )) {
                                return;
                              }
                            } catch (_) {}
                            if (mounted) {
                              setState(() => error = '请在 Google 账号中管理授权');
                            }
                          },
                  ),
                ),
              ] else ...[
                Text(address!, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                const Text('近 90 天 · 最多 10 封账单、收据和发票 · 仅下载勾选的原文及附件'),
              ],
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (items?.isEmpty == true) const Text('没有找到匹配邮件'),
              for (final item in items ?? const <GmailItem>[])
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.subject),
                  subtitle: Text(
                    '${item.from}\n${item.size > gmailLimit ? "超过 8 MB" : "约 ${(item.size / 1024).ceil()} KB"}',
                  ),
                  value: selected.contains(item.id),
                  onChanged: busy || item.size > gmailLimit
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            selected.add(item.id);
                          } else {
                            selected.remove(item.id);
                          }
                        }),
                ),
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton.icon(
          onPressed: busy || items != null && selected.isEmpty ? null : run,
          icon: Icon(
            address == null
                ? LucideIcons.logIn
                : items == null
                ? LucideIcons.search
                : LucideIcons.fileCheck,
          ),
          label: Text(
            address == null
                ? '登录 Google'
                : items == null
                ? '确认邮箱并查询'
                : '核对账单 · ${selected.length} 封',
          ),
        ),
      ),
    ),
  );
}
