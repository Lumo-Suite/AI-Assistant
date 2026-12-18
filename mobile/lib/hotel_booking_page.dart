import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'actions.dart';
import 'hotel_booking.dart';
import 'knowledge.dart';
import 'memory_store.dart';

class HotelBookingPage extends StatefulWidget {
  const HotelBookingPage({super.key, this.client, this.store});
  final http.Client? client;
  final MemoryStore? store;
  @override
  State<HotelBookingPage> createState() => _HotelBookingPageState();
}

class _HotelBookingPageState extends State<HotelBookingPage> {
  late final client = widget.client ?? http.Client();
  late final journal =
      widget.store ?? DeviceMemoryStore(name: 'assistant.hotel.orders.v1');
  late HotelBooking service = HotelBooking(client, journal);
  final fields = <String, TextEditingController>{};
  final scroll = ScrollController();
  int adults = 1, generation = 0;
  bool busy = false, confirming = false;
  String? error;
  String filter = '';
  Map<String, String> hotels = {};
  final chosen = <String>{};
  HotelStay? stay;
  List<HotelRate>? rates;
  HotelRate? rate;
  List<Memory> history = [];
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onHide: () {
        generation++;
        if (confirming) Navigator.of(context, rootNavigator: true).pop(false);
        for (final key in fields.keys) {
          if (!['城市三字码', '酒店时区', '入住日期', '退房日期'].contains(key)) {
            fields[key]?.clear();
          }
        }
        setState(() {
          confirming = false;
          rate = null;
        });
      },
    );
    run(() async {});
  }

  @override
  void dispose() {
    lifecycle.dispose();
    for (final f in fields.values) {
      f.dispose();
    }
    if (widget.client == null) client.close();
    scroll.dispose();
    super.dispose();
  }

  void top() {
    if (mounted && scroll.hasClients) scroll.jumpTo(0);
  }

  void reset() {
    for (final key in fields.keys) {
      if (!['城市三字码', '酒店时区', '入住日期', '退房日期', '本次访问令牌'].contains(key)) {
        fields[key]?.clear();
      }
    }
    stay = null;
    rate = null;
    rates = null;
    chosen.clear();
    hotels = {};
    filter = '';
    error = null;
    top();
  }

  String value(String label) => fields[label]?.text.trim() ?? '';
  String get token => value('本次访问令牌');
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
        error = '提交记录读取失败';
      }
      if (mounted) {
        setState(() => busy = false);
        top();
      }
    }
  }

  Widget receipt(Memory row) {
    final info = jsonDecode(row.body);
    final number = info['number'];
    final live = info['live'] == true;
    return ExpansionTile(
      key: ValueKey(row.revision),
      title: Text(
        '${live ? "正式" : "测试"} · ${number == null ? "待核实，勿重复提交" : "已确认 · $number"}',
      ),
      subtitle: Text(row.title),
      tilePadding: EdgeInsets.zero,
      children: [
        SelectableText(
          [
            info['details'],
            '报价编号 ${info['offerId']}',
            if (info['order'] != null) '订单编号 ${info['order']}',
          ].join('\n'),
        ),
        if (live && number != null)
          TextButton.icon(
            icon: const Icon(LucideIcons.calendarPlus),
            label: const Text('核对并添加到行程'),
            onPressed: busy
                ? null
                : () => Navigator.pop(context, hotelDraft(row)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = hotels.entries.where(
      (e) => '${e.key} ${e.value}'.toLowerCase().contains(filter),
    );
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('酒店房价与预订')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                children: [
                  Text(
                    'Amadeus · ${service.live ? "正式环境" : "测试环境"}',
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
                  if (stay == null) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('正式环境'),
                      value: service.live,
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              for (final f in fields.values) {
                                f.clear();
                              }
                              service = HotelBooking(client, journal, live: v);
                              reset();
                            }),
                    ),
                    field('城市三字码', hint: 'PAR'),
                    field('酒店时区', hint: 'Europe/Paris'),
                    field('入住日期', hint: 'YYYY-MM-DD', date: true),
                    field('退房日期', hint: 'YYYY-MM-DD', date: true),
                    DropdownButtonFormField<int>(
                      initialValue: adults,
                      decoration: const InputDecoration(
                        labelText: '成人 · 1 间客房',
                      ),
                      items: [
                        for (var i = 1; i <= 9; i++)
                          DropdownMenuItem(value: i, child: Text('$i 人')),
                      ],
                      onChanged: busy
                          ? null
                          : (v) => setState(() => adults = v!),
                    ),
                    field('本次访问令牌', secret: true),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      icon: const Icon(LucideIcons.search),
                      label: const Text('查询酒店'),
                      onPressed: busy ? null : () => run(findHotels),
                    ),
                    for (final row in history) receipt(row),
                  ] else ...[
                    TextButton.icon(
                      icon: const Icon(LucideIcons.arrowLeft),
                      label: const Text('修改查询'),
                      onPressed: busy ? null : () => setState(reset),
                    ),
                    Text(stay!.label),
                    field('本次访问令牌', secret: true),
                    if (rate case final selected?) ...[
                      TextButton.icon(
                        icon: const Icon(LucideIcons.list),
                        label: const Text('返回房价列表'),
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                rate = null;
                                top();
                              }),
                      ),
                      SelectableText(selected.details),
                      for (var i = 1; i <= adults; i++) ...[
                        field('名 $i'),
                        field('姓 $i'),
                        field('邮箱 $i'),
                        field('国际电话 $i', hint: '+8613800000000'),
                      ],
                      field('旅行代理联系邮箱'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(LucideIcons.clipboardCheck),
                        label: const Text('复价并核对预订'),
                        onPressed: busy ? null : () => run(checkout),
                      ),
                    ] else if (rates case final offers?) ...[
                      TextButton.icon(
                        icon: const Icon(LucideIcons.hotel),
                        label: const Text('重新选择酒店'),
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                rates = null;
                                filter = '';
                                top();
                              }),
                      ),
                      if (offers.isEmpty) const Text('所选酒店暂无可用报价'),
                      for (final offer in offers)
                        ExpansionTile(
                          key: ValueKey(offer.id),
                          tilePadding: EdgeInsets.zero,
                          title: Text(offer.name),
                          subtitle: Text(offer.price),
                          children: [
                            SelectableText(offer.details),
                            if (!offer.bookable(DateTime.now()))
                              Text(offer.restriction ?? '保留时间已过')
                            else
                              FilledButton.icon(
                                icon: const Icon(LucideIcons.bed),
                                label: const Text('填写住客'),
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        rate = offer;
                                        top();
                                      }),
                              ),
                          ],
                        ),
                    ] else ...[
                      TextField(
                        decoration: const InputDecoration(
                          labelText: '筛选酒店名称或编号',
                          prefixIcon: Icon(LucideIcons.search),
                        ),
                        onChanged: (v) =>
                            setState(() => filter = v.trim().toLowerCase()),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        icon: const Icon(LucideIcons.bed),
                        label: Text('查询房价 · 已选 ${chosen.length}/20'),
                        onPressed: busy || chosen.isEmpty
                            ? null
                            : () => run(() async {
                                rates = await service.search(
                                  stay!,
                                  chosen,
                                  token,
                                );
                              }),
                      ),
                      if (matches.isEmpty) const Text('暂无匹配酒店，请核对城市与时区'),
                      for (final item in matches)
                        CheckboxListTile(
                          title: Text(item.value),
                          subtitle: Text(item.key),
                          contentPadding: EdgeInsets.zero,
                          value: chosen.contains(item.key),
                          onChanged:
                              busy ||
                                  chosen.length >= 20 &&
                                      !chosen.contains(item.key)
                              ? null
                              : (v) => setState(() {
                                  if (v == true) {
                                    chosen.add(item.key);
                                  } else {
                                    chosen.remove(item.key);
                                  }
                                }),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget field(
    String name, {
    String? hint,
    bool date = false,
    bool secret = false,
  }) {
    final control = fields.putIfAbsent(name, () => TextEditingController());
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextField(
        key: ValueKey(name),
        controller: control,
        enabled: !busy,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: secret,
        decoration: InputDecoration(
          labelText: name,
          hintText: hint,
          suffixIcon: date
              ? IconButton(
                  tooltip: '选择$name',
                  icon: const Icon(LucideIcons.calendar),
                  onPressed: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      firstDate: DateUtils.dateOnly(now)
                          .subtract(const Duration(days: 1)),
                      lastDate: DateTime(now.year + 3),
                    );
                    if (picked != null && mounted) {
                      control.text = isoDay(picked);
                    }
                  },
                )
              : null,
        ),
      ),
    );
  }

  Future<void> findHotels() async {
    final query = HotelStay(
      value('城市三字码').toUpperCase(),
      value('入住日期'),
      value('退房日期'),
      value('酒店时区'),
      adults: adults,
    );
    final found = await service.hotels(query, token);
    if (!mounted) return;
    stay = query;
    hotels = found;
    chosen.clear();
  }

  Future<void> checkout() async {
    final selected = rate!;
    final guests = [
      for (var i = 1; i <= adults; i++)
        HotelGuest(
          value('名 $i'),
          value('姓 $i'),
          value('邮箱 $i'),
          value('国际电话 $i'),
        ),
    ];
    final agent = value('旅行代理联系邮箱');
    for (final (i, guest) in guests.indexed) {
      guest.body(i + 1);
    }
    if (!HotelGuest.validEmail(agent)) {
      throw const FormatException('请核对旅行代理联系邮箱');
    }
    final active = generation;
    bool valid() => mounted && generation == active;
    var submitted = false;
    try {
      await service.reserve(
        selected,
        guests,
        agent,
        token,
        active: valid,
        confirm: (fresh) async {
          if (!valid()) return false;
          confirming = true;
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              scrollable: true,
              title: Text(service.live ? '确认正式预订？' : '确认测试预订？'),
              content: Text(
                [
                  fresh.details,
                  for (final g in guests)
                    '${g.first} ${g.last} · ${g.email} · ${g.phone}',
                  '旅行代理 · $agent',
                  if (service.live)
                    '将向 Amadeus 提交住客资料并申请真实订单，可能产生费用。取消和改期须联系服务商。',
                ].join('\n'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(service.live ? '确认预订' : '确认测试提交'),
                ),
              ],
            ),
          );
          confirming = false;
          submitted = valid() && ok == true;
          return submitted;
        },
      );
    } finally {
      if (mounted) {
        if (submitted) {
          for (final f in fields.values) {
            f.clear();
          }
          reset();
        } else {
          rate = null;
          rates = null;
        }
      }
    }
  }
}
