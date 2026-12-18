import 'actions.dart';
import 'ledger_data.dart';

enum ReviewKind {
  all('全部'),
  duplicate('疑似重复'),
  expense('支出'),
  income('收入'),
  card('信用卡');

  const ReviewKind(this.label);
  final String label;
}

class ReviewFilter {
  ReviewFilter(this.kind, String query) {
    for (final term in query.trim().toLowerCase().split(RegExp(r'\s+'))) {
      if (term.isEmpty) continue;
      if (RegExp(r'^[¥￥]\d+(?:\.\d{1,2})?$').hasMatch(term)) {
        try {
          amounts.add(parseCents(term.substring(1)));
        } on FormatException {
          amounts.add(-1);
        }
      } else {
        words.add(term);
      }
    }
  }
  final ReviewKind kind;
  final amounts = <int>[];
  final words = <String>[];
  bool get active =>
      kind != ReviewKind.all || amounts.isNotEmpty || words.isNotEmpty;

  bool _matches(DateTime date, int cents, String name) {
    if (amounts.any((n) => n != cents.abs())) return false;
    if (words.isEmpty) return true;
    final text = '${isoDay(date)} ${yuan(cents)} $name'.toLowerCase();
    return words.every(text.contains);
  }

  bool bill(Bill b, bool duplicate) {
    final allowed = switch (kind) {
      ReviewKind.all => true,
      ReviewKind.duplicate => duplicate,
      ReviewKind.expense => b.cents < 0,
      ReviewKind.income => b.cents > 0,
      ReviewKind.card => false,
    };
    return allowed &&
        _matches(
          b.date,
          b.cents,
          '${b.category} ${b.note} ${b.reference ?? ''}',
        );
  }

  bool card(Position p) =>
      (kind == ReviewKind.all || kind == ReviewKind.card) &&
      _matches(p.date, p.outstanding, p.name);
}

Set<String> duplicateBills(Iterable<Bill> saved, Iterable<Bill> incoming) {
  final seen = saved.map((b) => (b.date, b.cents)).toSet();
  return {
    for (final bill in incoming)
      if (!seen.add((bill.date, bill.cents))) bill.id,
  };
}
