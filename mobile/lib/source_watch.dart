import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'knowledge.dart';
import 'airfare.dart';
import 'airport_board.dart';
import 'daily_alert.dart';
import 'product_offer.dart';
import 'memory_store.dart';
import 'rental_inventory.dart';
import 'source_reader.dart';

enum Topic {
  industry('行业'),
  competitor('竞品'),
  policy('政策'),
  market('市场'),
  fare('机票'),
  product('商品'),
  flight('航班动态'),
  rental('租车');

  const Topic(this.label);
  final String label;
}

class Bulletin {
  Bulletin(this.item, this.found, this.unread);
  final Observation item;
  final DateTime found;
  bool unread;
  Map<String, dynamic> toJson() => {
    'item': item,
    'found': found.toIso8601String(),
    'unread': unread,
  };
  factory Bulletin.decode(Map<String, dynamic> data) => Bulletin(
    Observation.decode(data['item']),
    DateTime.parse(data['found']),
    data['unread'],
  );
}

class SourceWatch {
  SourceWatch(this.topic, this.label, this.url, this.keywords);
  factory SourceWatch.rental(
    RentalCar car,
    RentalInventory inventory,
    DateTime now,
  ) {
    final w = SourceWatch(
      Topic.rental,
      '${car.city.label} · ${car.model}',
      car.web,
      const [],
    )..city = car.city;
    if (!inventory.cars.contains(car)) throw const FormatException('车辆不在本次查询中');
    w.updateRental(inventory, now);
    return w;
  }
  RentalCity? city;
  num? daily;
  DateTime? rentalStamp;
  void updateRental(RentalInventory inventory, DateTime now) {
    if (inventory.city != city ||
        !inventory.current(now) ||
        rentalStamp != null && inventory.stamp.isBefore(rentalStamp!)) {
      throw const FormatException('车辆数据已过期，请重新查询');
    }
    final car = inventory.cars.where((c) => c.web == url).singleOrNull;
    if (car != null && '${car.city.label} · ${car.model}' != label) {
      throw const FormatException('车型已变化，请重新核对');
    }
    final next = car?.daily;
    final old = daily;
    if (success == null || next != old) {
      final item = Observation(
        next?.toString() ?? 'none',
        next == null ? '本次列表未见该车' : '日均租金 ${city!.currency} $next',
        [
          if (success != null && old == null) '重新出现',
          if (old != null && next != null)
            '${next < old ? "降价" : "涨价"} ${city!.currency} ${(next - old).abs().toStringAsFixed(2)}',
          '具体日期与费用请向 Getaround 核实',
        ].join(' · '),
        url.toString(),
        inventory.stamp.toLocal().toString().substring(0, 16),
      );
      history.insert(0, Bulletin(item, now, success != null));
      if (history.length > 50) history.removeLast();
    }
    rentalStamp = inventory.stamp;
    daily = next;
    checked = success = now;
    failure = null;
  }

  SourceWatch.airport(HongKongFlight flight, String link)
    : topic = Topic.flight,
      label = flight.label,
      url = flight.page,
      keywords = const [],
      airport = flight,
      tripLink = link;
  HongKongFlight? airport;
  FlightReport? report;
  String? tripLink;
  String flightSummary(DateTime now) {
    final flight = airport!;
    if (flight.daysAway(now) > 1) return '出发或抵达前一天开始检查';
    if (flight.daysAway(now) < -1) return '监测已结束';
    final current = report;
    if (current == null) return failure ?? '等待机场发布';
    return [
      if (failure != null ||
          now.difference(current.updated) > const Duration(minutes: 30))
        '历史通报',
      current.headline(flight.date),
      current.details(null),
      '香港时间 ${current.published}',
    ].join(' · ');
  }

  SourceWatch.airfare(FareRoute route)
    : this._fare(route, route.label, route.search);
  SourceWatch._fare(FareRoute route, this.label, this.url)
    : topic = Topic.fare,
      keywords = const [],
      fare = route;
  FareRoute? fare;
  FareQuote? quote;
  ProductOffer? product;
  int? lastPrice;
  DateTime? quietUntil;
  String get fareStatus {
    if (fare!.expired(DateTime.now())) return '已过出发日';
    if (success == null) return '尚无有效查询';
    final q = quote;
    if (q == null) return '暂无报价';
    return [
      if (failure != null) '上次报价',
      q.label,
      if (fare!.reached(q.cents)) '达到目标价',
    ].join(' · ');
  }

  final Topic topic;
  final String label;
  final Uri url;
  final List<String> keywords;
  bool paused = false;
  DateTime? checked, success;
  String? failure, lastPage;
  final history = <Bulletin>[];
  final seen = <String>[];
  List<String> paragraphs = const [];
  int get unread => history.where((b) => b.unread).length;
  factory SourceWatch.create(
    Topic topic,
    String name,
    String link,
    String filter,
  ) {
    if (topic == Topic.flight) throw const FormatException('请从行程订单添加航班');
    if (topic == Topic.rental) throw const FormatException('请从租车比价添加车辆');
    if (topic == Topic.fare) throw const FormatException('请使用机票监测');
    if (topic == Topic.product && name.trim().isEmpty) {
      throw const FormatException('请填写比价组名称');
    }
    final url = sourceUri(link);
    final words = filter
        .split(RegExp('[,，]'))
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty)
        .toSet()
        .toList();
    if (words.length > 10 ||
        words.any((k) => k.length > 60) ||
        name.trim().length > 100) {
      throw const FormatException('最多 10 个关键词，每个不超过 60 字');
    }
    return SourceWatch(
      topic,
      name.trim().isEmpty ? url.host : name.trim(),
      url,
      words,
    );
  }
  factory SourceWatch.from(Memory row) {
    final data = jsonDecode(row.body);
    final topic = Topic.values.byName(data['topic']);
    final w = topic == Topic.flight
        ? SourceWatch.airport(
            HongKongFlight.from(data['airport']),
            data['tripLink'],
          )
        : topic == Topic.fare
        ? SourceWatch.airfare(FareRoute.from(data['fare']))
        : SourceWatch(
            topic,
            row.title,
            sourceUri(row.source),
            List<String>.from(data['keywords']),
          );
    w.paused = row.archived;
    if (topic == Topic.rental) {
      w.city = RentalCity.values.byName(data['city']);
      w.daily = data['daily'];
      w.rentalStamp = DateTime.parse(data['rentalStamp']);
    }
    if (data['report'] != null) w.report = FlightReport.from(data['report']);
    if (data['product'] != null) w.product = ProductOffer.from(data['product']);
    if (w.fare != null) {
      w.quote = data['quote'] == null ? null : FareQuote.from(data['quote']);
      w.lastPrice = data['lastPrice'];
      w.quietUntil = DateTime.tryParse(data['quietUntil'] ?? '');
    }
    w.checked = DateTime.tryParse(data['checked'] ?? '');
    w.success = DateTime.tryParse(data['success'] ?? '');
    w.failure = data['failure'];
    w.lastPage = data['page'];
    w.paragraphs = List<String>.from(data['paragraphs'] ?? const []);
    w.seen.addAll(List<String>.from(data['seen']));
    for (final item in data['history']) {
      w.history.add(Bulletin.decode(item));
    }
    return w;
  }
  Memory save([Memory? row]) {
    final value = jsonEncode({
      'topic': topic.name,
      if (city != null) ...{
        'city': city!.name,
        'daily': daily,
        'rentalStamp': rentalStamp!.toIso8601String(),
      },
      if (airport != null) ...{
        'airport': airport,
        'report': report,
        'tripLink': tripLink,
      },
      if (product != null) 'product': product,
      if (fare != null) ...{
        'fare': fare,
        'quote': quote,
        'lastPrice': lastPrice,
        'quietUntil': quietUntil?.toIso8601String(),
      },
      'keywords': keywords,
      'checked': checked?.toIso8601String(),
      'success': success?.toIso8601String(),
      'failure': failure,
      'page': lastPage,
      'paragraphs': paragraphs,
      'seen': seen,
      'history': history,
    });
    return row?.change(body: value, archived: paused) ??
        Memory(
          id: city != null
              ? 'rental-${sha256.convert(utf8.encode(url.toString()))}'
              : tripLink == null
              ? null
              : 'flight-$tripLink',
          subject: Subject.web,
          title: label,
          body: value,
          date: DateTime.now(),
          source: url.toString(),
          allowed: false,
          archived: paused,
        );
  }

  void update(Reading reading, DateTime now) {
    paragraphs = reading.paragraphs;
    final additions = <Bulletin>[];
    for (final item in reading.rows) {
      if (reading.page ? item.key == lastPage : seen.contains(item.key)) {
        continue;
      }
      additions.add(Bulletin(item, now, success != null));
    }
    if (reading.page) {
      lastPage = reading.rows.firstOrNull?.key;
    } else {
      final ids = {...reading.rows.map((r) => r.key), ...seen};
      seen
        ..clear()
        ..addAll(ids.take(300));
    }
    history.insertAll(0, additions);
    if (history.length > 50) history.removeRange(50, history.length);
    failure = null;
    checked = success = now;
  }

  Future<void> check(
    http.Client client,
    DateTime now, {
    Map<RentalCity, Future<RentalInventory>>? rentals,
    DateTime Function()? clock,
  }) async {
    try {
      if (city case final location?) {
        final inventory = await (rentals ?? {}).putIfAbsent(
          location,
          () => fetchRentals(
            client,
            location,
            clock: clock ?? () => now,
          ).timeout(const Duration(seconds: 20)),
        );
        updateRental(inventory, clock?.call() ?? now);
        return;
      }
      if (airport case final flight?) {
        if (!flight.active(now)) return;
        final next = await flight
            .read(client)
            .timeout(const Duration(seconds: 15));
        final previous = report;
        if (next.updated.isAfter(now.add(const Duration(minutes: 10))) ||
            previous != null && next.updated.isBefore(previous.updated)) {
          throw const FormatException('机场数据时间异常，已保留上次通报');
        }
        if (next.key != previous?.key) {
          final item = Observation(
            next.key,
            next.headline(flight.date),
            next.details(previous),
            flight.page.toString(),
            next.published,
          );
          final alert =
              previous != null ||
              next.cancelled ||
              (next.delay(flight.date) ?? 0) > 0;
          history.insert(0, Bulletin(item, now, alert));
          if (history.length > 50) history.removeLast();
        }
        report = next;
        checked = success = now;
        failure = null;
        return;
      }
      if (topic == Topic.product) {
        final next = await ProductOffer.read(
          client,
          url,
        ).timeout(const Duration(seconds: 15));
        final old = product;
        if (old != null && !old.sameProduct(next)) {
          throw const FormatException('商品、币种或成色已变化，请重新核对');
        }
        if (old == null ||
            old.amount != next.amount ||
            old.availability != next.availability) {
          final dropped = old != null && next.amount < old.amount;
          final available = old != null && !old.available && next.available;
          final item = Observation(
            '${next.amount}:${next.availability}',
            next.label,
            [
              if (dropped) '降价 ${next.display(old.amount - next.amount)}',
              if (available) '恢复供应',
              next.name,
            ].join(' · '),
            url.toString(),
            '',
          );
          history.insert(0, Bulletin(item, now, dropped || available));
          if (history.length > 50) history.removeLast();
        }
        product = next;
        checked = success = now;
        failure = null;
        return;
      }
      if (fare case final route?) {
        if (route.expired(now)) return;
        final next = await route
            .read(client)
            .timeout(const Duration(seconds: 15));
        if (next?.key != quote?.key || success == null) {
          final previous = lastPrice;
          final drop =
              next != null && previous != null && next.cents < previous;
          final reached =
              next != null &&
              route.reached(next.cents) &&
              (quote == null || !route.reached(quote!.cents));
          final returned = next != null && success != null && quote == null;
          final published = next?.published;
          final observation = Observation(
            next?.key ?? 'none',
            next?.label ?? '暂无报价',
            [
              if (drop) '降价 ${euros(previous - next.cents)}',
              if (reached) '达到目标价',
              if (returned) '重新有报价',
              if (next != null) next.times,
            ].join(' · '),
            route.search.toString(),
            published == null
                ? ''
                : DateTime.fromMillisecondsSinceEpoch(published)
                      .toString()
                      .substring(0, 16),
          );
          history.insert(
            0,
            Bulletin(observation, now, drop || reached || returned),
          );
          if (history.length > 50) history.removeLast();
        }
        quote = next;
        lastPrice = next?.cents ?? lastPrice;
        checked = success = now;
        failure = null;
        return;
      }
      update(
        await readSource(
          client,
          url,
          keywords,
          previous: paragraphs,
        ).timeout(const Duration(seconds: 15)),
        now,
      );
    } catch (e) {
      checked = now;
      failure = e is TimeoutException
          ? '来源响应超时'
          : e is FormatException && e.message.startsWith(RegExp('[一-龥]'))
          ? e.message
          : '读取失败，请检查网络和来源格式';
    }
  }
}

List<SourceWatch> productComparisons(
  Iterable<SourceWatch> watches,
  SourceWatch reference,
  DateTime now,
) {
  final item = reference.product;
  if (item == null) return [];
  final rows = watches.where((w) {
    final other = w.product;
    if (other == null ||
        w.paused ||
        w.failure != null ||
        w.success == null ||
        !other.available) {
      return false;
    }
    final age = now.difference(w.success!);
    return age >= Duration.zero &&
        age <= const Duration(hours: 24) &&
        w.label == reference.label &&
        item.currency == other.currency &&
        item.condition == other.condition;
  }).toList();
  return rows..sort((a, b) => a.product!.amount.compareTo(b.product!.amount));
}

Future<bool> checkSources({
  MemoryStore? store,
  String? id,
  bool background = false,
  http.Client Function()? openClient,
  Future<void> Function() onFlightChange = DailyAlert.flightChanged,
  DateTime? clock,
}) async {
  final db = store ?? DeviceMemoryStore.publicSources();
  final elapsed = Stopwatch()..start();
  final rows = await db.read();
  final now = clock ?? DateTime.now();
  final due = <Memory, SourceWatch>{};
  for (final row in rows) {
    if (row.archived || id != null && row.id != id) continue;
    final w = SourceWatch.from(row);
    if (w.fare?.expired(now) == true) continue;
    if (w.airport?.active(now) == false) continue;
    if (id == null &&
        w.checked != null &&
        !w.checked!.isAfter(now) &&
        now.difference(w.checked!) <
            (w.airport == null
                ? const Duration(hours: 1)
                : const Duration(minutes: 5))) {
      continue;
    }
    due[row] = w;
  }
  final queue = due.keys.toList()
    ..sort(
      (a, b) => (due[a]!.checked?.millisecondsSinceEpoch ?? 0).compareTo(
        due[b]!.checked?.millisecondsSinceEpoch ?? 0,
      ),
    );
  var ok = true;
  var notify = false;
  final rentals = <RentalCity, Future<RentalInventory>>{};
  for (final row in queue) {
    if (background && elapsed.elapsed > const Duration(seconds: 8)) break;
    if (!(await db.read()).any(
      (r) => r.id == row.id && r.revision == row.revision,
    )) {
      continue;
    }
    final client = openClient?.call() ?? http.Client();
    try {
      final w = due[row]!;
      final before = w.report?.key;
      await w.check(
        client,
        clock ?? DateTime.now(),
        rentals: rentals,
        clock: clock == null ? DateTime.now : () => clock,
      );
      await db.write(row, w.save(row));
      if (w.airport != null &&
          w.report?.key != before &&
          now.difference(w.report!.updated) <= const Duration(minutes: 30) &&
          w.history.firstOrNull?.unread == true) {
        notify = true;
      }
      if (w.failure != null) ok = false;
    } on FormatException {
      ok = false;
    } finally {
      client.close();
    }
  }
  if (notify) {
    try {
      await onFlightChange();
    } catch (_) {
      ok = false;
    }
  }
  return ok;
}
