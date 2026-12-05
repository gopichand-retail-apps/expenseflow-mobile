import 'dart:io';

import 'package:expenseflow/data/ledger_csv.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:flutter_test/flutter_test.dart';

Expense _expense({
  required String id,
  required String date,
  required Currency currency,
  required String amount,
  required String merchant,
  String category = 'Supplies',
  String categoryId = 'cat-1',
  String note = '',
  int revision = 1,
}) => Expense(
  id: id,
  draft: ExpenseDraft(
    date: BusinessDate.parse(date),
    amount: Money.parse(currency, amount),
    categoryId: categoryId,
    merchant: merchant,
    note: note,
  ),
  categoryName: category,
  revision: revision,
  createdAt: DateTime.utc(2026, 11, 1),
);

void main() {
  test('selectedExpensesCsv keeps currencies and exact minor units separate', () {
    final csv = selectedExpensesCsv([
      _expense(
        id: 'exp-usd',
        date: '2026-11-10',
        currency: Currency.usd,
        amount: '10.34',
        merchant: 'Paper Co',
        note: 'Box',
        revision: 2,
      ),
      _expense(
        id: 'exp-jpy',
        date: '2026-11-11',
        currency: Currency.jpy,
        amount: '900',
        merchant: 'Rail Ticket',
      ),
    ]);
    final lines = csv.trimRight().split('\r\n');
    expect(
      lines[0],
      'id,business_date,merchant,category,currency,amount,minor_units,note',
    );
    expect(
      lines[1],
      '"exp-usd","2026-11-10","Paper Co","Supplies","USD",10.34,1034,"Box"',
    );
    expect(
      lines[2],
      '"exp-jpy","2026-11-11","Rail Ticket","Supplies","JPY",900,900,""',
    );
  });

  test('neutralizes spreadsheet formula prefixes and quotes embedded quotes', () {
    final hazards = [
      '=SUM(A1)',
      '+1+1',
      '-cmd',
      '@SUM(1,2)',
      '\t=1',
      '\r=1',
      '\n=1',
      ' ＝1',
      '＋1',
      '－1',
      '＠A',
      'ACME "Quote", LLC',
    ];
    final expenses = [
      for (var i = 0; i < hazards.length; i++)
        _expense(
          id: 'h-$i',
          date: '2026-11-01',
          currency: Currency.usd,
          amount: '1.00',
          merchant: 'Safe',
          note: hazards[i],
        ),
    ];
    final csv = selectedExpensesCsv(expenses);
    expect(csv, contains('"\'=SUM(A1)"'));
    expect(csv, contains('"\'+1+1"'));
    expect(csv, contains('"\'-cmd"'));
    expect(csv, contains('"\'@SUM(1,2)"'));
    expect(csv, contains('"\'=1"'));
    expect(csv, contains('"\'＝1"'));
    expect(csv, contains('"\'＋1"'));
    expect(csv, contains('"\'－1"'));
    expect(csv, contains('"\'＠A"'));
    expect(csv, contains('"ACME ""Quote"", LLC"'));
  });

  test('prepareLedgerCsv tracks span, totals and outside-filter counts', () async {
    final root = await Directory.systemTemp.createTemp('ef-csv-test-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/export.csv');
    final preview = await prepareLedgerCsv(
      file,
      (visit) async {
        await visit([
          _expense(
            id: 'e-1',
            date: '2026-11-20',
            currency: Currency.usd,
            amount: '10.34',
            merchant: 'Paper Co',
          ),
          _expense(
            id: 'e-2',
            date: '2026-10-05',
            currency: Currency.jpy,
            amount: '900',
            merchant: 'Other',
          ),
        ]);
      },
      visibleScope: LedgerFilter(
        period: LedgerPeriod('2026-11'),
        currency: Currency.usd,
      ),
    );
    expect(preview.count, 2);
    expect(preview.firstDate, '2026-10-05');
    expect(preview.lastDate, '2026-11-20');
    expect(preview.totals, {Currency.usd: 1034, Currency.jpy: 900});
    expect(preview.outside, {Currency.jpy: 1});
    expect(await file.readAsString(), contains('"e-1","2026-11-20"'));
  });
}
