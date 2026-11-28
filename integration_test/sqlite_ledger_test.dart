import 'package:expenseflow/data/sqlite_ledger.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'native SQLite persists setup and one exact purchase after duplicate saves and reopen',
    (tester) async {
      final path =
          '${await getDatabasesPath()}/expenseflow-test-${newRecordId()}.sqlite';
      var ledger = await SqliteLedger.open(path);
      addTearDown(() async {
        await ledger.close();
        await deleteDatabase(path);
      });

      expect(await ledger.readSetup(), isNull);
      expect(await ledger.readLedger(), isEmpty);
      final book = BookSetup(
        name: 'Synthetic book',
        currency: Currency.usd,
        categoryName: 'Supplies',
      );
      final setup = await ledger.createBook(book);
      await expectLater(
        ledger.createBook(book),
        throwsA(LedgerIssue.bookExists),
      );
      final categoryId = setup.categories.single.id;
      final date = BusinessDate.parse('2026-11-27');
      final id = newRecordId();
      ExpenseDraft draft({String? category, String amount = '12.34'}) =>
          ExpenseDraft(
            date: date,
            amount: Money.parse(Currency.usd, amount),
            categoryId: category ?? categoryId,
            merchant: 'Synthetic Supply',
          );

      await expectLater(
        ledger.saveExpense(id, draft(category: 'missing')),
        throwsA(LedgerIssue.categoryUnavailable),
      );
      final receipts = await Future.wait([
        ledger.saveExpense(id, draft()),
        ledger.saveExpense(id, draft()),
      ]);
      expect(receipts.map((receipt) => receipt.id), [id, id]);
      expect(receipts.first.createdAt, receipts.last.createdAt);
      await expectLater(
        ledger.saveExpense(id, draft(amount: '12.35')),
        throwsA(LedgerIssue.saveConflict),
      );

      await ledger.close();
      final readOnly = await openDatabase(path, readOnly: true);
      try {
        final rows = await readOnly.rawQuery(
          'SELECT id, minor_units, typeof(minor_units) AS storage, revision FROM expense',
        );
        expect(rows, [
          {'id': id, 'minor_units': 1234, 'storage': 'integer', 'revision': 1},
        ]);
      } finally {
        await readOnly.close();
      }

      ledger = await SqliteLedger.open(path);
      expect((await ledger.readSetup())!.categories.single.id, categoryId);
      final reopened = (await ledger.readLedger()).single;
      expect(reopened.id, id);
      expect(reopened.draft.amount.minorUnits, 1234);
      expect(reopened.draft.date.iso, '2026-11-27');
    },
  );
}
