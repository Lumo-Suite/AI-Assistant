import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'source_reader.dart';

class ProductOffer {
  ProductOffer(
    this.name,
    this.sku,
    this.currency,
    this.amount,
    this.availability,
    this.condition,
  );
  final String name, sku, currency, availability, condition;
  // Prices in thousandths keep three-decimal currencies exact.
  final int amount;
  String display(int value) {
    final fraction = (value % 1000).toString().padLeft(3, '0');
    return '$currency ${value ~/ 1000}.${fraction.endsWith("0") ? fraction.substring(0, 2) : fraction}';
  }

  String get status => switch (availability) {
    'InStock' => '有货',
    'OutOfStock' || 'SoldOut' => '缺货',
    'PreOrder' => '预售',
    'BackOrder' => '待补货',
    'Discontinued' => '停产',
    'LimitedAvailability' => '库存有限',
    _ => '库存未确认',
  };
  bool get available =>
      availability == 'InStock' || availability == 'LimitedAvailability';
  String get label => '${display(amount)} · $status';
  bool sameProduct(ProductOffer other) =>
      sku == other.sku &&
      currency == other.currency &&
      condition == other.condition &&
      (sku.isNotEmpty || name == other.name);
  Map<String, dynamic> toJson() => {
    'name': name,
    'sku': sku,
    'currency': currency,
    'amount': amount,
    'stock': availability,
    'condition': condition,
  };
  factory ProductOffer.from(Map data) => ProductOffer(
    data['name'],
    data['sku'],
    data['currency'],
    data['amount'],
    data['stock'],
    data['condition'],
  );

  static Future<ProductOffer> read(http.Client client, Uri uri) async {
    final page = await publicDocument(client, uri);
    if (page.type != 'text/html') throw const FormatException('需要公开商品网页');
    final doc = html.parse(page.text);
    final products = <Map>[];
    void collect(dynamic value, int depth) {
      if (depth > 8) return;
      if (value is List) {
        for (final v in value) {
          collect(v, depth + 1);
        }
      } else if (value is Map) {
        final kind = value['@type'];
        if (kind == 'Product' || kind is List && kind.contains('Product')) {
          products.add(value);
        }
        collect(value['@graph'], depth + 1);
      }
    }

    for (final tag in doc.querySelectorAll(
      'script[type="application/ld+json"]',
    )) {
      try {
        collect(jsonDecode(tag.text), 0);
      } on FormatException {
        continue;
      }
    }
    if (products.length != 1) throw const FormatException('未识别到唯一的结构化商品');
    final p = products.single;
    final value = p['offers'];
    final offer = value is List ? value.singleOrNull : value;
    if (offer is! Map || offer['@type'] != 'Offer') {
      throw const FormatException('缺少单一报价，请核对商品规格');
    }
    final name = p['name']?.toString().trim() ?? '';
    final sku = [
      p['sku'],
      offer['sku'],
      p['gtin'],
      p['mpn'],
    ].whereType<Object>().join('|');
    final currency = offer['priceCurrency']?.toString().toUpperCase() ?? '';
    final raw = offer['price'].toString().trim();
    if (name.isEmpty ||
        name.length > 240 ||
        sku.length > 240 ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        !RegExp(r'^\d{1,10}(\.\d{1,3}0*)?$').hasMatch(raw)) {
      throw const FormatException('商品价格或币种格式无效');
    }
    final parts = raw.split('.');
    final amount =
        int.parse(parts.first) * 1000 +
        (parts.length == 1
            ? 0
            : int.parse(parts.last.padRight(3, '0').substring(0, 3)));
    if (amount == 0) throw const FormatException('商品报价必须大于零');
    String code(String field) {
      final s = offer[field]?.toString().split('/').last ?? '';
      if (s.length > 64) throw const FormatException('商品状态无效');
      return s;
    }

    return ProductOffer(
      name,
      sku,
      currency,
      amount,
      code('availability'),
      code('itemCondition'),
    );
  }
}
