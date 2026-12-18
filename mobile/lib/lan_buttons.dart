import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'ledger_delta.dart';
import 'ledger_data.dart';
import 'ledger_lan.dart';

String checkedTarget(String input) {
  lanTarget(input);
  return input.trim();
}

Future<DeltaReview?> duplexDialog(
  BuildContext context,
  DeviceKey device,
  Channel peer,
  Book book, {
  required Future<void> Function(Channel) verify,
  required Future<void> Function(Channel, Book?) persist,
}) async {
  final addresses = await lanAddresses();
  if (!context.mounted) return null;
  return showDialog<DeltaReview>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _Duplex(
      addresses: addresses,
      fingerprint: device.fingerprint(peer.remote),
      create: (auto) => LedgerExchange(
        device,
        peer,
        book,
        verify: verify,
        persist: persist,
        autoMerge: auto,
      ),
    ),
  );
}

class _Duplex extends StatefulWidget {
  const _Duplex({
    required this.addresses,
    required this.fingerprint,
    required this.create,
  });
  final List<InternetAddress> addresses;
  final String fingerprint;
  final LedgerExchange Function(bool) create;
  @override
  State<_Duplex> createState() => _DuplexState();
}

class _DuplexState extends State<_Duplex> {
  bool host = false,
      continuous = false,
      auto = false,
      working = false,
      finished = false,
      cancelled = false;
  String input = '';
  String port = '45678';
  String? status, error;
  late InternetAddress? selected = widget.addresses.firstOrNull;
  LedgerExchange? exchange;
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onPause: cancel, onHide: cancel);
  }

  void cancel() {
    if (!mounted || cancelled) return;
    cancelled = true;
    exchange?.close();
    if (!working) Navigator.pop(context);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    exchange?.close();
    super.dispose();
  }

  Future<void> start() async {
    if (working || finished) return;
    LanTarget? target;
    try {
      if (!host) target = lanTarget(input);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    var session = widget.create(auto);
    exchange = session;
    setState(() {
      working = true;
      error = null;
      status = '正在同步';
    });
    try {
      final repeat = host && continuous;
      final deadline = DateTime.now().add(const Duration(hours: 8));
      var rounds = 0;
      while (true) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          status = '等待已结束';
          break;
        }
        final result = await session.start(
          connect: target,
          listen: host ? selected : null,
          port: repeat ? int.tryParse(port) ?? -1 : 0,
          wait: repeat ? remaining : const Duration(minutes: 2),
          ready: (endpoint) {
            if (mounted && !cancelled) {
              setState(
                () => status =
                    '等待双向连接 · ${repeat ? "本次最多 8 小时 · 已同步 $rounds 次" : "2 分钟内有效"}\n${endpoint.address.address}:${endpoint.port}',
              );
            }
          },
        );
        if (!mounted || cancelled) return;
        if (result == ExchangeResult.reviewHere) {
          Navigator.pop(context, session.pending);
          return;
        }
        status = result == ExchangeResult.reviewThere
            ? '等待对方核对'
            : '已同步 · 本机合并 ${session.merged} 项';
        if (!repeat || result != ExchangeResult.synced) break;
        rounds++;
        session = LedgerExchange(
          session.local,
          session.peer,
          session.book,
          autoMerge: auto,
          verify: session.verify,
          persist: session.persist,
        );
        exchange = session;
      }
    } on TimeoutException {
      status = '等待已结束';
    } catch (e) {
      status = null;
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '同步中断，重新连接可继续';
    } finally {
      if (mounted) {
        if (cancelled) {
          Navigator.pop(context);
        } else {
          setState(() {
            working = false;
            finished = true;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<DeltaReview>(
    canPop: !working,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) cancel();
    },
    child: AlertDialog(
      title: const Text('局域网双向同步'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('设备指纹 · ${widget.fingerprint}'),
          const SizedBox(height: 12),
          if (!working && !finished) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('连接')),
                ButtonSegment(value: true, label: Text('等待')),
              ],
              selected: {host},
              onSelectionChanged: (v) => setState(() {
                host = v.single;
                error = null;
              }),
            ),
            if (!host)
              TextField(
                maxLength: 21,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: '对端地址与端口',
                  hintText: '192.168.1.5:45678',
                ),
                onChanged: (v) => input = v,
              )
            else if (selected == null)
              const Text('没有可用的 IPv4 局域网连接')
            else
              DropdownButton<InternetAddress>(
                isExpanded: true,
                value: selected,
                items: [
                  for (final ip in widget.addresses)
                    DropdownMenuItem(value: ip, child: Text(ip.address)),
                ],
                onChanged: (ip) => setState(() => selected = ip),
              ),
            if (host && selected != null) ...[
              SwitchListTile(
                title: const Text('前台持续等待'),
                subtitle: const Text('最长 8 小时，离开页面即停止'),
                contentPadding: EdgeInsets.zero,
                value: continuous,
                onChanged: (v) => setState(() => continuous = v),
              ),
              if (continuous)
                TextFormField(
                  initialValue: port,
                  keyboardType: TextInputType.number,
                  maxLength: 5,
                  decoration: const InputDecoration(labelText: '固定端口'),
                  onChanged: (v) => port = v,
                ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('本次自动合并无冲突的独立流水'),
              value: auto,
              onChanged: (v) => setState(() => auto = v),
            ),
          ],
          if (working) const LinearProgressIndicator(),
          if (status != null) SelectableText(status!),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: cancel, child: Text(finished ? '关闭' : '取消')),
        if (!working && !finished)
          FilledButton.icon(
            onPressed: host && selected == null ? null : start,
            icon: const Icon(LucideIcons.refreshCw),
            label: const Text('开始同步'),
          ),
      ],
    ),
  );
}

List<Widget> lanButtons(
  BuildContext context,
  DeviceKey device,
  Channel peer, {
  required bool busy,
  required Future<void> Function(Future<void> Function()) run,
  required Future<Channel> Function() prepare,
  required Future<DeltaReview> Function(Uint8List) preview,
  required Future<void> Function(DeltaReview) accept,
}) {
  Future<void> connect(bool send) async {
    final addresses = send ? await lanAddresses() : <InternetAddress>[];
    if (!context.mounted) return;
    if (send && addresses.isEmpty) {
      throw const FormatException('没有可用的 IPv4 局域网连接');
    }
    final review = await showDialog<DeltaReview>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Transfer(
        device: device,
        peer: peer,
        addresses: addresses,
        prepare: prepare,
        preview: preview,
      ),
    );
    if (context.mounted && review != null) await accept(review);
  }

  return [
    if (peer.canSend(device) || peer.sent != null)
      TextButton.icon(
        icon: const Icon(LucideIcons.wifi),
        label: Text(peer.sent == null ? '局域网发送' : '局域网重发'),
        onPressed: busy ? null : () => run(() => connect(true)),
      ),
    if (!peer.canSend(device))
      TextButton.icon(
        icon: const Icon(LucideIcons.arrowDownToLine),
        label: const Text('局域网接收'),
        onPressed: busy ? null : () => run(() => connect(false)),
      ),
  ];
}

class _Transfer extends StatefulWidget {
  const _Transfer({
    required this.device,
    required this.peer,
    required this.addresses,
    required this.prepare,
    required this.preview,
  });
  final DeviceKey device;
  final Channel peer;
  final List<InternetAddress> addresses;
  final Future<Channel> Function() prepare;
  final Future<DeltaReview> Function(Uint8List) preview;
  @override
  State<_Transfer> createState() => _TransferState();
}

class _TransferState extends State<_Transfer> {
  late final transfer = LedgerLan(widget.device, widget.peer);
  late final AppLifecycleListener lifecycle;
  late InternetAddress? selected = widget.addresses.firstOrNull;
  String input = '';
  String? status, error;
  bool working = false, finished = false, cancelled = false;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onHide: cancel, onPause: cancel);
  }

  @override
  void dispose() {
    lifecycle.dispose();
    transfer.close();
    super.dispose();
  }

  void cancel() {
    if (cancelled || !mounted) return;
    stop();
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
  }

  void stop() {
    cancelled = true;
    transfer.close();
  }

  Future<void> start() async {
    final address = selected;
    LanTarget? target;
    if (address == null) {
      try {
        target = lanTarget(input);
      } on FormatException catch (e) {
        setState(() => error = e.message);
        return;
      }
    }
    setState(() {
      working = true;
      error = null;
      status = '正在连接';
    });
    try {
      if (address != null) {
        await transfer.offer(
          address,
          ready: (endpoint) {
            if (mounted && !cancelled) {
              setState(
                () => status =
                    '等待接收 · 2 分钟内有效\n${endpoint.address.address}:${endpoint.port}',
              );
            }
          },
          prepare: () async {
            if (!mounted || cancelled) throw const FormatException('传输已取消');
            setState(() => status = '正在发送');
            return widget.prepare();
          },
        );
        if (mounted && !cancelled) setState(() => status = '已送达，待对方确认合并');
      } else {
        final result = await transfer.fetch(target!, widget.preview);
        if (mounted && !cancelled) Navigator.pop(context, result);
      }
    } catch (e) {
      if (mounted && !cancelled) {
        setState(() {
          status = null;
          error = e is TimeoutException
              ? '连接超时，请重新连接'
              : e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
              ? e.message
              : '传输中断，请核对局域网权限、地址和设备授权后重试';
        });
      }
    } finally {
      if (mounted && !cancelled) {
        setState(() {
          working = false;
          finished = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<DeltaReview>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) stop();
    },
    child: AlertDialog(
      scrollable: true,
      title: Text(selected == null ? '接收加密账本' : '发送加密账本'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('设备指纹 · ${widget.device.fingerprint(widget.peer.remote)}'),
          const SizedBox(height: 12),
          if (!working && !finished)
            if (selected == null)
              TextField(
                autocorrect: false,
                enableSuggestions: false,
                maxLength: 21,
                decoration: const InputDecoration(
                  labelText: '发送端地址与端口',
                  hintText: '192.168.1.5:45678',
                ),
                onChanged: (v) => input = v,
              )
            else
              DropdownButton<InternetAddress>(
                isExpanded: true,
                value: selected,
                items: [
                  for (final ip in widget.addresses)
                    DropdownMenuItem(value: ip, child: Text(ip.address)),
                ],
                onChanged: (ip) => setState(() => selected = ip),
              ),
          if (working) const LinearProgressIndicator(),
          if (status != null) SelectableText(status!),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: cancel, child: Text(finished ? '关闭' : '取消')),
        if (!working && !finished)
          FilledButton.icon(
            onPressed: start,
            icon: const Icon(LucideIcons.wifi),
            label: Text(selected == null ? '连接' : '开始发送'),
          ),
      ],
    ),
  );
}
