import 'actions.dart';
import 'ledger_data.dart';
import 'statement.dart';

String _merchant(String value) => value.split(' · ').first.trim().toLowerCase();

class _Index {
  final ids = <String, Bill>{},
      references = <String, Bill>{},
      vouchers = <String, Bill>{};
  void add(Bill b) {
    ids[b.id] = b;
    if (b.voucher != null) vouchers[b.voucher!.key] = b;
    if (b.reference != null) references[b.reference!] = b;
    for (final p in b.proofs) {
      add(
        Bill(
          p.date,
          b.category,
          b.cents,
          p.note,
          id: p.id,
          reference: p.reference,
        ),
      );
    }
  }

  Bill? prior(Bill b) =>
      vouchers[b.voucher?.key] ?? ids[b.id] ?? references[b.reference];
  bool contains(Bill b) {
    final old = prior(b);
    if (old == null || old.cents != b.cents) return false;
    final v = b.voucher;
    if (v != null) {
      return old.voucher?.key == v.key &&
          old.voucher?.date == v.date &&
          _merchant(old.voucher!.merchant) == _merchant(v.merchant);
    }
    return old.date == b.date &&
        (old.id == b.id ||
            _merchant(old.note) == _merchant(b.note) && old.note.isNotEmpty);
  }
}

class Reconciliation {
  Reconciliation(this.book, List<Bill> rows) {
    final known = _Index();
    for (final b in book.items) {
      known.add(b);
      if (!book.linked(b.id)) (amounts[b.cents] ??= []).add(b);
    }
    final seen = <String>{};
    for (final b in rows) {
      final prior = known.prior(b);
      if (prior != null) {
        if (known.contains(b)) {
          repeated++;
          continue;
        }
        // Older imports stored only the invoice fingerprint. Recover the
        // missing metadata without allowing a second row with the same ID.
        if (b.voucher != null &&
            prior.voucher == null &&
            prior.id == b.id &&
            prior.date == b.date &&
            prior.cents == b.cents &&
            prior.refunds.isEmpty &&
            book.items.contains(prior) &&
            !book.linked(prior.id) &&
            seen.add(b.id)) {
          requiredLinks[b.id] = prior;
        } else {
          conflicts.add(
            '编号 ${b.voucher?.number ?? b.reference ?? b.id} · 日期、金额或商户冲突，未入账\n原记录 ${isoDay(prior.date)} ${prior.note} · ¥${yuan(prior.cents)}\n导入 ${isoDay(b.date)} ${b.note} · ¥${yuan(b.cents)}',
          );
          disputed.add(b);
          continue;
        }
      }
      known.add(b);
      candidates.add(b);
    }
  }
  final Book book;
  final amounts = <int, List<Bill>>{};
  final requiredLinks = <String, Bill>{};
  final candidates = <Bill>[], disputed = <Bill>[];
  final conflicts = <String>[];
  int repeated = 0;

  List<Bill> matches(Bill input) {
    final required = requiredLinks[input.id];
    if (required != null) return [required];
    final voucher = input.voucher;
    final name = _merchant(voucher?.merchant ?? input.note);
    int distance(Bill b) =>
        b.date.difference(voucher?.date ?? input.date).inDays.abs();
    bool merchant(Bill b) =>
        name.length >= 2 && b.note.toLowerCase().contains(name);
    int score(Bill b) => distance(b) - (merchant(b) ? 365 : 0);
    final list = [
      for (final b in amounts[input.cents] ?? const <Bill>[])
        if (voucher != null
            ? b.voucher == null && b.refunds.isEmpty
            : b.date == input.date || distance(b) <= 3 && merchant(b))
          b,
    ];
    list.sort((a, b) => score(a).compareTo(score(b)));
    return list;
  }

  Book apply(
    List<Bill> picked,
    Map<String, Bill> links,
    List<Position> cards,
    Map<String, int> limits,
  ) {
    final existing = {for (final b in book.items) b.id: b};
    final newRows = <Bill>[];
    final keys = book.vouchers.keys.toSet();
    final ids = <String>{};
    for (final b in picked) {
      if (!ids.add(b.id)) throw const FormatException('流水重复');
      final v = b.voucher;
      if (v != null && !keys.add(v.key)) throw const FormatException('发票重复');
      final target = links[b.id] ?? requiredLinks[b.id];
      if (target == null) {
        if (existing.containsKey(b.id)) throw const FormatException('流水已存在');
        newRows.add(b);
      } else {
        if (existing[target.id] != target || !matches(b).contains(target)) {
          throw const FormatException('关联已变更，请重新选择');
        }
        existing[target.id] = v != null
            ? target.withVoucher(v)
            : target.withProofs([
                ...target.proofs,
                StatementProof(b.id, b.date, b.note, b.reference),
              ]);
      }
    }
    return book.copy(
      items: [...newRows, ...existing.values],
      positions: [...book.positions, ...cards],
      budgets: limits,
    );
  }
}

ImportPlan recordedMail(Book book, ImportPlan plan) {
  final index = _Index();
  for (final b in book.items) {
    index.add(b);
  }
  final cards = {for (final p in book.positions) p.id: p};
  return ImportPlan(
    plan.rows.where(index.contains).toList(),
    [],
    plan.positions
        .where(
          (c) => cards[c.id]?.cents == c.cents && cards[c.id]?.date == c.date,
        )
        .toList(),
  );
}
