import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'documents.dart';
import 'knowledge.dart';
import 'office.dart';

class LabValue {
  LabValue(this.name, this.value, this.unit, this.lower, this.upper) {
    if (name.trim().isEmpty ||
        unit.trim().isEmpty ||
        ![value, lower, upper].every((v) => v.isFinite) ||
        lower > upper) {
      throw const FormatException('请核对指标、单位和参考范围');
    }
  }
  final String name, unit;
  final double value, lower, upper;
  bool get outside => value < lower || value > upper;
  String get line => '$name $value $unit $lower ~ $upper';
  static const _number = r'(-?\d+(?:\.\d+)?)';
  static const _range =
      '$_number'
      r'\s*(?:-|~|～|至|–|—)\s*'
      '$_number';
  static const _unit = r'([^\s,，<>=≤≥↑↓]{1,32})';
  static const _start =
      r'^([^\d<>=≤≥].{0,79}?)\s+'
      '$_number'
      r'(?:\s*([↑↓]|[HL](?=\s))\s*|\s+)';
  static const _end = r'(?:\s+([↑↓HL]))?$';
  static final _standard = RegExp(
    '$_start$_unit'
    r'\s+'
    '$_range$_end',
  );
  static final _alternate = RegExp(
    '$_start$_range'
    r'\s+'
    '$_unit$_end',
  );
  static LabValue? parse(String line, {bool stored = false}) {
    final row = line.trim().replaceFirst(RegExp(r'^\d{1,3}[.、]?\s+'), '');
    final standard = _standard.firstMatch(row);
    final m = standard ?? _alternate.firstMatch(row);
    if (m == null) return null;
    final name = m[1]!.trim(), unit = m[standard != null ? 4 : 6]!;
    if (!stored && RegExp(r'[<>=≤≥]|\s-?\d+(?:\.\d+)?$').hasMatch(name) ||
        !RegExp(r'[a-zA-Z%μµ一-龥]').hasMatch(unit)) {
      return null;
    }
    final value = double.parse(m[2]!);
    final i = standard != null ? 5 : 4;
    final lower = double.parse(m[i]!), upper = double.parse(m[i + 1]!);
    if (lower > upper || ![value, lower, upper].every((v) => v.isFinite)) {
      return null;
    }
    for (final flag in [m[3], m[7]].nonNulls) {
      if ((flag == '↑' || flag == 'H') ? value <= upper : value >= lower) {
        return null;
      }
    }
    return LabValue(name, value, unit, lower, upper);
  }

  static List<LabValue> checked(String text, {bool stored = false}) {
    final values = <LabValue>[];
    final known = <(String, String)>{};
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final v = parse(line, stored: stored);
      if (v == null || !known.add((v.name, v.unit))) {
        throw const FormatException('指标重复或格式不完整');
      }
      values.add(v);
    }
    if (values.isEmpty) throw const FormatException('至少需要一项指标和参考范围');
    return values;
  }
}

class LabReport {
  LabReport(this.record) : values = LabValue.checked(record.body, stored: true);
  final Memory record;
  final List<LabValue> values;
  String get member => record.source;
  static Memory create({
    required String owner,
    required DateTime date,
    required String text,
    required String file,
    required Uint8List bytes,
  }) {
    if (owner.trim().isEmpty || bytes.isEmpty) {
      throw const FormatException('请填写成员并选择原件');
    }
    return Memory(
      subject: Subject.document,
      title: file,
      source: owner.trim(),
      date: date,
      body: LabValue.checked(text).map((v) => v.line).join('\n'),
      allowed: false,
      digest: sha256.convert(bytes).toString(),
      fileName: file,
    );
  }

  List<({LabValue value, DateTime date})> history(
    LabValue metric,
    Iterable<LabReport> reports,
  ) {
    return [
      for (final other in reports)
        if (other.member == member && other.record.date.isBefore(record.date))
          for (final v in other.values)
            if (v.name == metric.name) (value: v, date: other.record.date),
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  ({LabValue value, DateTime date})? previous(
    LabValue metric,
    Iterable<LabReport> reports,
  ) {
    final rows = history(
      metric,
      reports,
    ).where((e) => e.value.unit == metric.unit).take(2).toList();
    if (rows.isEmpty || rows.length == 2 && rows.first.date == rows.last.date) {
      return null;
    }
    return rows.first;
  }
}

// Only combine boxes on the same baseline. Never fill gaps from adjacent rows.
String labRows(List<dynamic> boxes) {
  final cells = [
    for (final b in boxes)
      (
        text: b[0] as String,
        x: b[1] as num,
        y: b[2] as num,
        height: b[3] as num,
      ),
  ]..sort((a, b) => a.y.compareTo(b.y));
  final lines = <String>[];
  final heading = RegExp(
    r'^(?:检验项目|检测项目|项目名称|项目|test|analyte)$',
    caseSensitive: false,
  );
  num? divider;
  for (var start = 0; start < cells.length;) {
    final first = cells[start];
    var end = start + 1;
    while (end < cells.length &&
        cells[end].y - first.y <= first.height * 0.45 &&
        cells[end].y - first.y <= cells[end].height * 0.45) {
      end++;
    }
    final row = cells.sublist(start, end)..sort((a, b) => a.x.compareTo(b.x));
    // Repeated headings mark side-by-side panels. Keep incomplete lines
    // separate too, so a value can never borrow the other panel's range.
    final starts = [
      for (final (i, cell) in row.indexed)
        if (heading.hasMatch(cell.text.trim())) i,
    ];
    if (starts.isNotEmpty &&
        row.any(
          (e) => RegExp(r'结果|result', caseSensitive: false).hasMatch(e.text),
        )) {
      divider = starts.length == 2
          ? (row[starts.last - 1].x + row[starts.last].x) / 2
          : null;
    }
    final split = divider == null ? -1 : row.indexWhere((e) => e.x >= divider!);
    if (split > 0) {
      lines.add(row.take(split).map((e) => e.text).join(' '));
      lines.add(row.skip(split).map((e) => e.text).join(' '));
    } else {
      lines.add(row.map((e) => e.text).join(' '));
    }
    start = end;
  }
  return lines.join('\n');
}

Future<Uint8List> readLabFile(
  Stream<Uint8List> chunks,
  bool Function() active,
) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in chunks) {
    if (!active()) throw const FormatException('请重新解锁成员');
    if (chunk.length > maxFileSize - bytes.length) {
      throw const FormatException('文件超过 10 MB');
    }
    bytes.add(chunk);
  }
  if (bytes.isEmpty) throw const FormatException('原件为空');
  return bytes.takeBytes();
}

Future<String> labText(String name, Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > maxFileSize) {
    throw const FormatException('原件需在 10 MB 以内');
  }
  final ext = name.split('.').last.toLowerCase();
  if (ext == 'pdf') return pdfText(bytes, maxChars: maxText);
  if (ext == 'txt') return utf8.decode(bytes);
  if (!['jpg', 'jpeg', 'png', 'heic'].contains(ext)) {
    throw const FormatException('请选择图片、PDF 或文本文件');
  }
  return labRows(
    await const MethodChannel('assistant/receipt')
            .invokeListMethod<dynamic>('lab', bytes) ??
        [],
  );
}
