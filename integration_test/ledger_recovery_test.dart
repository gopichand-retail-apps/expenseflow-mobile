import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:expenseflow/data/ledger_backup.dart';
import 'package:expenseflow/data/ledger_csv.dart';
import 'package:expenseflow/data/schema.dart';
import 'package:expenseflow/data/sqlite_ledger.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/domain/receipt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'restores exact mixed-currency SQLite records and receipts or rolls back',
    (_) async {
      final root = await _workspace('recovery-fixtures-');
      final sourcePath = '${root.path}/source.sqlite';
      final freshPath = '${root.path}/fresh.sqlite';
      final source = await SqliteLedger.open(sourcePath);
      var fresh = await SqliteLedger.open(freshPath);
      addTearDown(() async {
        await source.close();
        await fresh.close();
        await root.delete(recursive: true);
      });
      final book = await source.createBook(
        BookSetup(
          name: 'Synthetic market',
          currency: Currency.usd,
          categoryName: 'Paper',
        ),
      );
      await source.saveCategory('Travel');
      await expectLater(
        source.saveCategory('  pAPER '),
        throwsA(LedgerIssue.categoryDuplicate),
      );
      final paper = book.categories.single;
      final travel = (await source.readCategories()).last;
      final first = await source.saveExpense(
        newRecordId(),
        _draft(paper, '2026-11-01', Currency.usd, '12.34', 'Paper'),
      );
      final second = await source.saveExpense(
        newRecordId(),
        _draft(travel, '2026-11-30', Currency.jpy, '800', 'Rail'),
      );
      final october = await source.saveExpense(
        newRecordId(),
        _draft(paper, '2026-10-31', Currency.eur, '1.23', 'Prior month'),
      );
      final attached = await source.changeReceipt(
        first,
        await ReceiptImage.validate(_png),
      );
      final corrected = await source.editExpense(
        attached,
        _draft(travel, '2026-11-02', Currency.usd, '17.25', '=Paper, "Co"'),
      );
      await expectLater(
        source.deleteExpense(attached),
        throwsA(LedgerIssue.staleExpense),
      );
      await source.saveCategory(travel.name, previous: travel, archived: true);
      expect((await source.readCategories()).last.usage, 2);
      expect((await source.readSetup())!.categories.map((item) => item.id), [
        paper.id,
      ]);
      expect(
        (await source.review(LedgerPeriod('2026-11')))
            .map((row) => (row.currency, row.minorUnits)),
        [(Currency.jpy, 800), (Currency.usd, 1725)],
      );
      expect(
        (await source.readLedger(
          filter: LedgerFilter(
            period: LedgerPeriod('2026-11'),
            category: travel,
            currency: Currency.usd,
          ),
        )).map((item) => item.id),
        [corrected.id],
      );

      final selection = await source.readSelection({
        corrected.id: corrected.revision,
        october.id: october.revision,
      });
      await expectLater(
        source.readSelection({corrected.id: attached.revision}),
        throwsA(LedgerIssue.staleExpense),
      );
      final csv = selectedExpensesCsv(selection);
      expect(csv, contains('"\'=Paper, ""Co""","Travel","USD",17.25,1725'));
      expect(csv, contains('"EUR",1.23,123'));
      expect(csv, isNot(contains(second.id)));

      final backup = File('${root.path}/market.efbackup');
      await LedgerBackup(source, sourcePath).writeTo(backup);
      final restore = LedgerBackup(fresh, freshPath);
      final legacy = File('${root.path}/schema-two-v1.efbackup');
      final sourceRows = await source.withArchiveRows(
        (rows) => rows.read().toList(),
      );
      final legacyPayload = utf8.encode(
        jsonEncode({
          'schema': 2,
          'currencyExponents': {'USD': 2, 'EUR': 2, 'JPY': 0},
          'tables': {
            for (final table in ledgerTables.keys)
              table: [
                for (final row in sourceRows.where((row) => row.table == table))
                  if (table == 'receipt')
                    {
                      ...row.fields,
                      'data': base64Encode(row.fields['data'] as Uint8List),
                    }
                  else
                    row.fields,
              ],
          },
        }),
      );
      await legacy.writeAsBytes([
        ...ascii.encode(
          'ExpenseFlow Backup 1\n${sha256.convert(legacyPayload)}\n',
        ),
        ...legacyPayload,
      ]);
      final legacyPreview = await restore.stage(legacy);
      expect(legacyPreview.preview.receiptCount, 1);
      expect(legacyPreview.preview.totals[Currency.usd], 1725);
      await legacyPreview.close();

      final preview = await restore.stage(backup);
      expect(preview.preview.bookName, book.book.name);
      expect(preview.preview.categoryCount, 2);
      expect(preview.preview.expenseCount, 3);
      expect(preview.preview.receiptCount, 1);
      expect(preview.preview.totals, {
        Currency.usd: 1725,
        Currency.jpy: 800,
        Currency.eur: 123,
      });
      await preview.close();
      expect(await fresh.readSetup(), isNull);

      final invalid = File('${root.path}/damaged.efbackup');
      final damagedBytes = await backup.readAsBytes();
      final partial = File('${root.path}/truncated.efbackup');
      await partial.writeAsBytes(
        damagedBytes.sublist(0, damagedBytes.length - 40),
      );
      await expectLater(
        restore.stage(partial),
        throwsA(LedgerIssue.invalidBackup),
      );
      damagedBytes[damagedBytes.length - 2] ^= 1;
      await invalid.writeAsBytes(damagedBytes);
      await expectLater(
        restore.stage(invalid),
        throwsA(LedgerIssue.invalidBackup),
      );
      expect(await fresh.readSetup(), isNull);

      final staged = await restore.stage(backup);
      try {
        const interrupted = FormatException('Synthetic cancellation');
        await expectLater(
          staged.commit(
            progress: (done, total) {
              if (done == total) throw interrupted;
            },
          ),
          throwsA(same(interrupted)),
        );
        expect(await fresh.readSetup(), isNull);
        final fault = await openDatabase(freshPath, singleInstance: false);
        try {
          await fault.execute(
            'CREATE TRIGGER fail_import BEFORE INSERT ON receipt '
            "BEGIN SELECT RAISE(ABORT, 'synthetic interruption'); END",
          );
          await expectLater(
            staged.commit(),
            throwsA(LedgerIssue.storageUnavailable),
          );
          expect(await fresh.readSetup(), isNull);
          expect(await fresh.readLedger(), isEmpty);
          await fault.execute('DROP TRIGGER fail_import');
        } finally {
          await fault.close();
        }
        await staged.commit();
        await expectLater(staged.commit(), throwsA(LedgerIssue.bookExists));
      } finally {
        await staged.close();
      }

      await fresh.close();
      fresh = await SqliteLedger.open(freshPath);
      final before = await _snapshot(source);
      final after = await _snapshot(fresh);
      expect(after, before);
      final restored = (await fresh.readLedger()).singleWhere(
        (item) => item.id == corrected.id,
      );
      expect(restored.revision, 3);
      expect(restored.receiptId, corrected.receiptId);
      expect(
        (await fresh.readReceipt(restored.receiptId!))!.sha256Hex,
        sha256.convert(_png).toString(),
      );
      await expectLater(
        LedgerBackup(fresh, freshPath).stage(invalid),
        throwsA(LedgerIssue.invalidBackup),
      );
      expect(await _snapshot(fresh), before);
      await fresh.deleteExpense(restored);
      expect(await fresh.readReceipt(restored.receiptId!), isNull);
      expect(
        (await fresh.review(LedgerPeriod('2026-11'))).single.minorUnits,
        800,
      );
    },
  );

  testWidgets(
    'migrates populated SQLite v1 and accepts its receipt-free backup',
    (_) async {
      final root = await _workspace('migration-fixtures-');
      final path = '${root.path}/version-one.sqlite';
      final destination = '${root.path}/restored.sqlite';
      final book = {
        'id': 'book',
        'singleton': 1,
        'name': 'Synthetic v1',
        'currency': 'USD',
        'locale': 'en-US',
      };
      final category = {
        'id': 'category',
        'book_id': 'book',
        'name': 'Paper',
        'normalized_name': 'paper',
        'archived': 0,
      };
      final expense = {
        'id': 'expense',
        'book_id': 'book',
        'category_id': 'category',
        'business_date': '2026-11-28',
        'currency': 'USD',
        'minor_units': 1234,
        'merchant': 'Paper',
        'note': null,
        'revision': 1,
        'created_at': '2026-11-28T00:00:00.000Z',
        'updated_at': '2026-11-28T00:00:00.000Z',
      };
      final old = await openDatabase(
        path,
        version: 1,
        onCreate: createLedgerSchema,
      );
      await old.insert('book', book);
      await old.insert('category', category);
      await old.insert('expense', expense);
      await old.close();
      final migrated = await SqliteLedger.open(path);
      final target = await SqliteLedger.open(destination);
      addTearDown(() async {
        await target.close();
        await migrated.close();
        await root.delete(recursive: true);
      });
      final payload = jsonEncode({
        'schema': 1,
        'currencyExponents': {'USD': 2, 'EUR': 2, 'JPY': 0},
        'tables': {
          'book': [book],
          'category': [category],
          'expense': [expense],
        },
      });
      final file = File('${root.path}/old.efbackup');
      await file.writeAsString(
        'ExpenseFlow Backup 1\n${sha256.convert(utf8.encode(payload))}\n$payload',
      );
      final staged = await LedgerBackup(target, destination).stage(file);
      try {
        expect(staged.preview.receiptCount, 0);
        await staged.commit();
      } finally {
        await staged.close();
      }
      expect(await _snapshot(target), await _snapshot(migrated));
    },
  );
}

ExpenseDraft _draft(
  Category category,
  String date,
  Currency currency,
  String amount,
  String merchant,
) => ExpenseDraft(
  date: BusinessDate.parse(date),
  amount: Money.parse(currency, amount),
  categoryId: category.id,
  merchant: merchant,
);

Future<Directory> _workspace(String prefix) async {
  final root = await Directory(await getDatabasesPath())
      .create(recursive: true);
  return root.createTemp(prefix);
}

final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);

Future<List<Map<String, Object?>>> _snapshot(SqliteLedger ledger) =>
    ledger.withArchiveRows(
      (rows) => rows.read().map((row) => {row.table: row.fields}).toList(),
    );
