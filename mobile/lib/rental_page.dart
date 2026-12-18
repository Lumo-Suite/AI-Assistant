import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import 'itinerary.dart';
import 'mail_sync.dart';
import 'memory_store.dart';
import 'rental_inventory.dart';
import 'source_page.dart';
import 'source_watch.dart';

class RentalPage extends StatefulWidget {
  const RentalPage({
    super.key,
    this.load,
    this.open,
    this.clock,
    this.store,
    this.schedule,
  });
  final MemoryStore? store;
  final Future<void> Function()? schedule;
  final Future<RentalInventory> Function(RentalCity)? load;
  final Future<bool> Function(Uri)? open;
  final DateTime Function()? clock;
  @override
  State<RentalPage> createState() => _RentalPageState();
}

class _RentalPageState extends State<RentalPage> {
  late final store = widget.store ?? DeviceMemoryStore.publicSources();
  final client = http.Client();
  final budget = TextEditingController();
  final keyword = TextEditingController();
  RentalCity city = RentalCity.paris;
  RentalInventory? inventory;
  RentalCar? opened;
  int seats = 1;
  bool automatic = false, busy = false;
  String? error;
  Timer? expiry;
  late final AppLifecycleListener lifecycle;
  DateTime get now => (widget.clock ?? DateTime.now)();
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    expiry?.cancel();
    client.close();
    budget.dispose();
    keyword.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy) return;
    expiry?.cancel();
    setState(() {
      busy = true;
      inventory = null;
      error = null;
    });
    try {
      final data =
          await (widget.load?.call(city) ?? fetchRentals(client, city));
      if (!mounted) return;
      if (data.city != city || !data.current(now)) {
        throw const FormatException('车辆信息已过期，请重新查询');
      }
      inventory = data;
      expiry = Timer(data.expires.difference(now), () {
        if (mounted) setState(() {});
      });
    } catch (e) {
      error = e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '租车数据读取失败，请检查网络后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> details(RentalCar car) async {
    if (busy || inventory?.current(now) != true) {
      setState(() {});
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final ok =
          await (widget.open?.call(car.web) ??
              launchUrl(car.web, mode: LaunchMode.externalApplication));
      if (!ok) throw StateError('unavailable');
      opened = car;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法打开车辆页面')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> watch(RentalCar car) async {
    if (busy) return;
    final data = inventory!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('监测这辆车？'),
        scrollable: true,
        content: Text(
          '${car.city.label} · ${car.model}\n${car.average}\n\n定期向 Getaround 查询该城市的公开列表，可能消耗移动流量。日均租金和列表变化会记入动态监测。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(LucideIcons.bell),
            label: const Text('开始监测'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => busy = true);
    String message;
    try {
      final row = SourceWatch.rental(car, data, now).save();
      if ((await store.read()).any((r) => r.id == row.id)) {
        message = '已添加过这辆车，请查看租车监测';
      } else {
        await store.write(null, row);
        message = '已添加到租车监测';
        try {
          await (widget.schedule ?? scheduleSources)();
        } catch (_) {
          message = '监测已保存，后台调度失败，请在租车监测中手动检查';
        }
      }
    } catch (e) {
      message = e is FormatException ? e.message : '保存失败，请检查监测列表';
    }
    if (mounted) {
      setState(() => busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final limit = budget.text.trim();
    final amount = limit.isEmpty ? null : num.tryParse(limit);
    final invalid =
        limit.isNotEmpty &&
        (amount == null ||
            !amount.isFinite ||
            amount <= 0 ||
            !RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(limit));
    final data = inventory;
    final fresh = data?.current(now) == true;
    final cars = fresh && !invalid
        ? data!.filter(
            seats: seats,
            automatic: automatic,
            budget: amount,
            keyword: keyword.text,
          )
        : <RentalCar>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('租车比价'),
        actions: [
          IconButton(
            tooltip: '租车监测',
            icon: const Icon(LucideIcons.bell),
            onPressed: busy
                ? null
                : () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SourcePage(
                        store: store,
                        schedule: widget.schedule,
                        initial: Topic.rental,
                      ),
                    ),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
              itemCount: cars.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<RentalCity>(
                        initialValue: city,
                        decoration: const InputDecoration(labelText: '取车城市'),
                        items: [
                          for (final option in RentalCity.values)
                            DropdownMenuItem(
                              value: option,
                              child: Text(option.label),
                            ),
                        ],
                        onChanged: busy
                            ? null
                            : (v) => setState(() {
                                if (v == null || v == city) return;
                                expiry?.cancel();
                                city = v;
                                inventory = null;
                                error = null;
                                budget.clear();
                                keyword.clear();
                              }),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              initialValue: seats,
                              decoration: const InputDecoration(
                                labelText: '最少座位',
                              ),
                              items: [
                                for (var n = 1; n <= 9; n++)
                                  DropdownMenuItem(
                                    value: n,
                                    child: Text('$n 座'),
                                  ),
                              ],
                              onChanged: (v) => setState(() => seats = v!),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: budget,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: '日预算 · ${city.currency}',
                                errorText: invalid ? '请输入正数' : null,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('仅自动挡'),
                        value: automatic,
                        onChanged: (v) => setState(() => automatic = v),
                      ),
                      FilledButton.icon(
                        icon: Icon(
                          data == null
                              ? LucideIcons.search
                              : LucideIcons.refreshCw,
                        ),
                        label: Text(data == null ? '查询车辆' : '刷新车辆'),
                        onPressed: busy || invalid ? null : refresh,
                      ),
                      if (busy) const LinearProgressIndicator(),
                      if (error != null)
                        Text(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      if (opened case final car?)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(LucideIcons.calendarPlus),
                          title: const Text('登记已确认的租车订单'),
                          subtitle: Text('${car.city.label} · ${car.model}'),
                          onTap: busy
                              ? null
                              : () => Navigator.pop(context, car.draft()),
                        ),
                      if (data != null && !fresh) const Text('车辆信息已过期，请刷新'),
                      if (fresh) ...[
                        TextField(
                          controller: keyword,
                          decoration: const InputDecoration(
                            labelText: '筛选车型',
                            prefixIcon: Icon(LucideIcons.search),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Getaround · ${cars.length} 辆 · ${localStamp(data!.stamp.toLocal())}',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const Text('平均租金仅供参考。指定日期的可租情况、保险、押金和退改条款以服务商为准。'),
                        if (cars.isEmpty && !invalid) const Text('暂无符合条件的车辆'),
                      ],
                    ],
                  );
                }
                final car = cars[index - 1];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(car.model),
                  subtitle: Text('${car.label}\n${car.average}'),
                  trailing: IconButton(
                    tooltip: '监测这辆车',
                    icon: const Icon(LucideIcons.bellPlus, size: 20),
                    onPressed: busy ? null : () => watch(car),
                  ),
                  titleAlignment: ListTileTitleAlignment.top,
                  leading: const Icon(LucideIcons.externalLink, size: 18),
                  onTap: busy ? null : () => details(car),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
