import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'itinerary.dart';
import 'knowledge.dart';
import 'memory_store.dart';
import 'transfer_booking.dart';

class TransferBookingPage extends StatefulWidget {
  const TransferBookingPage({
    super.key,
    this.store,
    this.client,
    this.onCancelled,
  });
  final Future<bool> Function(Memory)? onCancelled;
  final MemoryStore? store;
  final http.Client? client;
  @override
  State<TransferBookingPage> createState() => _TransferBookingPageState();
}

class _TransferBookingPageState extends State<TransferBookingPage>
    with WidgetsBindingObserver {
  late final client = widget.client ?? http.Client();
  late final journal =
      widget.store ?? DeviceMemoryStore(name: 'assistant.airport.transfer.v1');
  late TransferBooking api = TransferBooking(client, journal);
  final fields = <String, TextEditingController>{};
  List<Memory> history = [];
  List<TransferOffer>? offers;
  TransferOffer? selected;
  bool busy = false;
  bool confirming = false;
  int session = 0;
  final localStatus = <String, String>{};
  String? error;
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    run(() async {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused) {
      return;
    }
    session++;
    fields['本次访问令牌']?.clear();
    fields['旅行账户参考号']?.clear();
    if (confirming && mounted) {
      Navigator.of(context, rootNavigator: true).pop(false);
    }
    if (mounted) setState(() => confirming = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.client == null) client.close();
    for (final c in fields.values) {
      c.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (e) {
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '操作未完成，请核对网络、提交记录和本机存储';
    } finally {
      try {
        history = await journal.read();
      } catch (_) {
        error = '提交记录读取失败，请重试';
      }
      if (mounted) {
        setState(() => busy = false);
        if (error != null && scroll.hasClients) scroll.jumpTo(0);
      }
    }
  }

  String value(String label) => fields[label]?.text.trim() ?? '';
  Widget field(String label, {String? hint, bool secret = false}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: ValueKey(label),
      enabled: !busy,
      controller: fields.putIfAbsent(label, () => TextEditingController()),
      autocorrect: false,
      enableSuggestions: false,
      obscureText: secret,
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );
  void reset() {
    offers = null;
    selected = null;
    error = null;
    for (final key in ['名', '姓', '电子邮箱', '国际电话', '旅行账户参考号', '航班号']) {
      fields[key]?.clear();
    }
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> search() async {
    final route = TransferRoute(
      value('出发机场').toUpperCase(),
      value('到达机场').toUpperCase(),
      value('当地出发时间'),
      value('出发时区'),
    );
    offers = await api.search(route, value('本次访问令牌'));
    if (mounted) scroll.jumpTo(0);
  }

  Future<void> submit() async {
    final active = session;
    final quote = selected!;
    final passenger = TransferPassenger(
      value('名'),
      value('姓'),
      value('电子邮箱'),
      value('国际电话'),
      value('旅行账户参考号'),
      flight: value('航班号').toUpperCase(),
    );
    var confirmed = false;
    try {
      await api.reserve(
        quote,
        passenger,
        value('本次访问令牌'),
        confirm: () async {
          setState(() => confirming = true);
          confirmed =
              await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(api.live ? '提交正式预订？' : '提交测试预订？'),
                  content: Text(
                    [
                      quote.details,
                      '${passenger.first} ${passenger.last}',
                      passenger.phone,
                      passenger.email,
                      if (passenger.flight.isNotEmpty) passenger.flight,
                      '旅行账户 · 尾号 ${passenger.account.length > 4 ? passenger.account.substring(passenger.account.length - 4) : "****"}',
                      if (api.live) '将向 Amadeus 发送乘客与结算信息，可能产生实际费用。',
                    ].join('\n'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(api.live ? '确认预订并结算' : '确认测试提交'),
                    ),
                  ],
                ),
              ) ==
              true;
          if (mounted) setState(() => confirming = false);
          return mounted && confirmed && active == session;
        },
      );
    } finally {
      if (confirmed && mounted) {
        fields['本次访问令牌']?.clear();
        reset();
      }
    }
  }

  Future<void> sync(Memory row) async {
    if (widget.onCancelled == null) return;
    try {
      localStatus[row.id] = await widget.onCancelled!(row)
          ? '本机行程已取消'
          : '未找到关联行程';
    } catch (e) {
      localStatus[row.id] = '外部已退订，本机同步失败，请核对行程后重试';
    }
    if (mounted && scroll.hasClients) scroll.jumpTo(0);
  }

  Widget receipt(Memory row) {
    final info = jsonDecode(row.body);
    final live = info['live'] == true;
    final number = info['number'];
    final state = switch (info['cancel']) {
      'confirmed' => '已退订 · $number',
      'pending' => '退订待核实 · $number',
      _ => number == null ? '待核实，勿重复提交' : '已确认 · $number',
    };
    return ExpansionTile(
      key: ValueKey(row.revision),
      tilePadding: EdgeInsets.zero,
      title: Text('${live ? "正式" : "测试"} · $state'),
      subtitle: Text([info['route'], ?localStatus[row.id]].join('\n')),
      children: [
        SelectableText(
          '${info["details"]}\n报价编号 ${info["quote"]}${number == null ? "" : "\n订单编号 ${info['order']}"}',
        ),
        if (number != null && info['cancel'] == null && api.live == live)
          TextButton.icon(
            icon: const Icon(LucideIcons.calendarX),
            label: Text(live ? '申请外部退订' : '测试退订'),
            onPressed: busy
                ? null
                : () => run(() async {
                    try {
                      final active = session;
                      final result = await api.cancel(
                        row,
                        value('本次访问令牌'),
                        confirm: () async {
                          setState(() => confirming = true);
                          final agreed = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              scrollable: true,
                              title: Text(live ? '取消正式订单？' : '取消测试订单？'),
                              content: Text(
                                '${info["details"]}\n确认号 $number\n可能收取取消费，退款金额需向服务商核实。',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('保留订单'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('确认退订'),
                                ),
                              ],
                            ),
                          );
                          confirming = false;
                          return mounted && agreed == true && active == session;
                        },
                      );
                      if (result != null && live) await sync(result);
                    } finally {
                      confirming = false;
                      if (mounted) fields['本次访问令牌']?.clear();
                    }
                  }),
          ),
        if (live && info['cancel'] == 'confirmed') ...[
          const Text('退款情况请向服务商核实。'),
          if (widget.onCancelled != null)
            TextButton.icon(
              icon: const Icon(LucideIcons.refreshCw),
              label: const Text('仅同步本机行程'),
              onPressed: busy ? null : () => run(() => sync(row)),
            ),
        ],
        if (live && number != null && info['cancel'] == null)
          TextButton.icon(
            icon: const Icon(LucideIcons.calendarPlus),
            label: const Text('核对并添加到行程'),
            onPressed: busy
                ? null
                : () => Navigator.pop(
                    context,
                    OrderDraft(LegKind.transfer, LegState.booked, {
                      ...Map<String, String>.from(info['fields']),
                      '订单号': number,
                      transferOrderKey: info['order'],
                    }, warning: '请按确认单补齐到达时间和时区，修改或删除本机行程不会更改外部订单。'),
                  ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('机场接送'),
        actions: [
          IconButton(
            onPressed: busy ? null : () => run(() async {}),
            tooltip: '刷新提交记录',
            icon: const Icon(LucideIcons.refreshCw),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              children: [
                Text(
                  'Amadeus · ${api.live ? "正式环境" : "测试环境"}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (busy && !confirming) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (offers == null) ...[
                  for (final row in history) receipt(row),
                  SwitchListTile(
                    title: const Text('正式环境'),
                    contentPadding: EdgeInsets.zero,
                    value: api.live,
                    onChanged: busy
                        ? null
                        : (v) => setState(() {
                            fields['本次访问令牌']?.clear();
                            api = TransferBooking(client, journal, live: v);
                            error = null;
                          }),
                  ),
                  field('出发机场', hint: 'CDG'),
                  field('到达机场', hint: 'ORY'),
                  field('当地出发时间', hint: '2027-03-08 10:30'),
                  field('出发时区', hint: 'Europe/Paris'),
                  field('本次访问令牌', secret: true),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(search),
                    icon: const Icon(LucideIcons.search),
                    label: const Text('查询单人接送'),
                  ),
                ] else ...[
                  TextButton.icon(
                    onPressed: busy ? null : () => setState(reset),
                    icon: const Icon(LucideIcons.arrowLeft),
                    label: const Text('重新查询'),
                  ),
                  if (selected case final offer?) ...[
                    Text(offer.details),
                    if (value('本次访问令牌').isEmpty) field('本次访问令牌', secret: true),
                    field('名'),
                    field('姓'),
                    field('电子邮箱'),
                    field('国际电话', hint: '+8613800000000'),
                    field(
                      '航班号',
                      hint: offer.settings.contains('FLIGHT_NUMBER_REQUIRED')
                          ? '必填'
                          : '选填',
                    ),
                    field('旅行账户参考号', hint: '不接受银行卡号', secret: true),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: busy ? null : () => run(submit),
                      icon: const Icon(LucideIcons.clipboardCheck),
                      label: const Text('核对预订'),
                    ),
                  ] else if (offers!.isEmpty)
                    const Text('暂无匹配报价')
                  else
                    for (final offer in offers!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${offer.provider} · ${offer.price}'),
                        subtitle: Text(
                          [offer.details, ?offer.restriction].join('\n'),
                        ),
                        trailing: offer.restriction == null
                            ? const Icon(LucideIcons.chevronRight)
                            : null,
                        onTap: busy || offer.restriction != null
                            ? null
                            : () => setState(() {
                                selected = offer;
                                scroll.jumpTo(0);
                              }),
                      ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
