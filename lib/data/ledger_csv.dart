import 'dart:io';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';

const _header =
    'id,business_date,merchant,category,currency,amount,minor_units,note\r\n';

final class LedgerCsvPreview {
  int count = 0;
  String? firstDate;
  String? lastDate;
  final totals = <Currency, int>{};
  final outside = <Currency, int>{};

  void add(Expense expense, LedgerFilter? visibleScope) {
    final date = expense.draft.date.iso;
    final amount = expense.draft.amount;
    count++;
    if (firstDate == null || date.compareTo(firstDate!) < 0) firstDate = date;
    if (lastDate == null || date.compareTo(lastDate!) > 0) lastDate = date;
    totals.update(
      amount.currency,
      (total) => total + amount.minorUnits,
      ifAbsent: () => amount.minorUnits,
    );
    if (visibleScope != null && !visibleScope.includes(expense)) {
      outside.update(amount.currency, (count) => count + 1, ifAbsent: () => 1);
    }
  }
}

Future<LedgerCsvPreview> prepareLedgerCsv(
  File file,
  Future<void> Function(Future<void> Function(List<Expense>)) visit, {
  LedgerFilter? visibleScope,
}) async {
  final output = await file.open(mode: FileMode.write);
  final preview = LedgerCsvPreview();
  try {
    await output.writeString(_header);
    await visit((rows) async {
      final chunk = StringBuffer();
      for (final expense in rows) {
        preview.add(expense, visibleScope);
        chunk.write(_row(expense));
      }
      await output.writeString(chunk.toString());
    });
    await output.flush();
    return preview;
  } finally {
    await output.close();
  }
}

String selectedExpensesCsv(Iterable<Expense> expenses) {
  final csv = StringBuffer(_header);
  for (final expense in expenses) {
    csv.write(_row(expense));
  }
  return csv.toString();
}

String _row(Expense expense) {
  final draft = expense.draft;
  final fields = [
    _cell(expense.id),
    _cell(draft.date.iso),
    _cell(draft.merchant),
    _cell(expense.categoryName),
    _cell(draft.amount.currency.code),
    draft.amount.decimal,
    draft.amount.minorUnits,
    _cell(draft.note ?? ''),
  ];
  return "${fields.join(',')}\r\n";
}

final _formula = RegExp(
  r'^(?:[\t\r\n]|[\s\u0000-\u0020\u007f-\u009f\ufeff]*[=+\-@＝＋－＠])',
);

String _cell(String text) {
  final value = _formula.hasMatch(text) ? "'$text" : text;
  return '"${value.replaceAll('"', '""')}"';
}
