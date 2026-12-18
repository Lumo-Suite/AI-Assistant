import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ledger_delta.dart';
import 'ledger_data.dart';

String checkedTarget(String input) => throw UnsupportedError('LAN');

Future<DeltaReview?> duplexDialog(
  BuildContext context,
  DeviceKey device,
  Channel peer,
  Book book, {
  required bool allowHidden,
  required Future<void> Function(Channel) verify,
  required Future<void> Function(Channel, Book?) persist,
}) async => null;

List<Widget> lanButtons(
  BuildContext context,
  DeviceKey device,
  Channel peer, {
  required bool busy,
  required Future<void> Function(Future<void> Function()) run,
  required Future<Channel> Function() prepare,
  required Future<DeltaReview> Function(Uint8List) preview,
  required Future<void> Function(DeltaReview) accept,
}) => const [];
