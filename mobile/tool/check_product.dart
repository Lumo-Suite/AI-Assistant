import 'dart:io';

import 'package:ai_assistant/product_offer.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final client = http.Client();
  try {
    final offer = await ProductOffer.read(
      client,
      Uri.parse(args.single),
    ).timeout(const Duration(seconds: 15));
    stdout.writeln('${offer.name} · ${offer.sku} · ${offer.label}');
  } finally {
    client.close();
  }
}
