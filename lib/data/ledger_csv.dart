import '../domain/ledger.dart';

String selectedExpensesCsv(Iterable<Expense> expenses) {
  final csv = StringBuffer(
    'id,business_date,merchant,category,currency,amount,minor_units,note\r\n',
  );
  for (final expense in expenses) {
    final draft = expense.draft;
    csv.write(
      [
        _cell(expense.id),
        _cell(draft.date.iso),
        _cell(draft.merchant),
        _cell(expense.categoryName),
        _cell(draft.amount.currency.code),
        draft.amount.decimal,
        draft.amount.minorUnits,
        _cell(draft.note ?? ''),
      ].join(','),
    );
    csv.write('\r\n');
  }
  return csv.toString();
}

final _formula = RegExp(
  r'^(?:[\t\r\n]|[\s\u0000-\u0020\u007f-\u009f\ufeff]*[=+\-@＝＋－＠])',
);

String _cell(String text) {
  final value = _formula.hasMatch(text) ? "'$text" : text;
  return '"${value.replaceAll('"', '""')}"';
}
