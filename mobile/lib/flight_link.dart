import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'airport_board.dart';
import 'itinerary.dart';
import 'memory_store.dart';

String? flightLink(Reservation? order) {
  if (order == null ||
      order.current.kind != LegKind.flight ||
      order.current.state == LegState.cancelled) {
    return null;
  }
  final leg = order.current;
  return sha256
      .convert(
        utf8.encode(
          jsonEncode([
            order.record.id,
            leg['名称'],
            leg['出发地'],
            leg['目的地'],
            leg.start.toIso8601String(),
            leg.end.toIso8601String(),
          ]),
        ),
      )
      .toString();
}

Future<bool> detachFlight(MemoryStore db, String key) async {
  for (final row in await db.read()) {
    if (row.id == 'flight-$key') {
      await db.write(row, null);
      return true;
    }
  }
  return false;
}

class FlightLinkDialog extends StatefulWidget {
  const FlightLinkDialog({super.key, required this.leg});
  final Leg leg;
  @override
  State<FlightLinkDialog> createState() => _FlightLinkDialogState();
}

class _FlightLinkDialogState extends State<FlightLinkDialog> {
  late final leg = widget.leg;
  late bool arrival = RegExp(
    '香港|HKG|Hong Kong',
    caseSensitive: false,
  ).hasMatch(leg['目的地']);
  late String number = normalizedFlight(leg['名称']) ?? '';
  String airport(bool inbound) {
    final raw = leg[inbound ? '出发地' : '目的地'].toUpperCase();
    return RegExp(r'\b[A-Z]{3}\b').firstMatch(raw)?.group(0) ?? '';
  }

  late String other = airport(arrival);
  String? error;
  String get date => hkDate(arrival ? leg.end : leg.start);
  void confirm() {
    try {
      final flight = HongKongFlight(number, arrival, other, date);
      if (flight.daysAway(DateTime.now()) < -1) {
        throw const FormatException('已过机场监测日期');
      }
      Navigator.pop(context, flight);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('香港机场动态'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(leg.route),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('离港'),
              icon: Icon(LucideIcons.planeTakeoff),
            ),
            ButtonSegment(
              value: true,
              label: Text('抵港'),
              icon: Icon(LucideIcons.planeLanding),
            ),
          ],
          selected: {arrival},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() {
            arrival = v.single;
            other = airport(arrival);
            error = null;
          }),
        ),
        const SizedBox(height: 8),
        Text('香港当地日期 · $date'),
        TextFormField(
          initialValue: number,
          decoration: const InputDecoration(labelText: '航班号'),
          textCapitalization: TextCapitalization.characters,
          onChanged: (v) => number = v,
        ),
        TextFormField(
          key: ValueKey(arrival),
          initialValue: other,
          decoration: InputDecoration(
            labelText: arrival ? '出发机场三字码' : '到达机场三字码',
          ),
          textCapitalization: TextCapitalization.characters,
          onChanged: (v) => other = v,
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        icon: const Icon(LucideIcons.bell),
        label: const Text('确认监测'),
        onPressed: confirm,
      ),
    ],
  );
}
