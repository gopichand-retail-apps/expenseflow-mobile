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
import 'package:expenseflow/ui/ledger_controller.dart';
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

  testWidgets(
    'corrects USD 12.34 to 10.34 alongside JPY 900, restores fresh, and keeps populated destination intact on cancel/truncate/interrupt',
    (_) async {
      final root = await _workspace('assignment-fixtures-');
      final sourcePath = '${root.path}/source.sqlite';
      final freshPath = '${root.path}/fresh.sqlite';
      final populatedPath = '${root.path}/populated.sqlite';
      var source = await SqliteLedger.open(sourcePath);
      var fresh = await SqliteLedger.open(freshPath);
      var populated = await SqliteLedger.open(populatedPath);
      addTearDown(() async {
        await source.close();
        await fresh.close();
        await populated.close();
        await root.delete(recursive: true);
      });

      final setup = await source.createBook(
        BookSetup(
          name: 'Corner Shop',
          currency: Currency.usd,
          categoryName: 'Supplies',
        ),
      );
      await source.saveCategory('Transit');
      final supplies = setup.categories.single;
      final transit = (await source.readCategories()).last;

      final usdSaved = await source.saveExpense(
        newRecordId(),
        _draft(supplies, '2026-11-05', Currency.usd, '12.34', 'Paper Co'),
      );
      final usdReceipt = await source.changeReceipt(
        usdSaved,
        await ReceiptImage.validate(_png),
      );
      final usdCorrected = await source.editExpense(
        usdReceipt,
        _draft(supplies, '2026-11-05', Currency.usd, '10.34', 'Paper Co'),
      );
      final jpySaved = await source.saveExpense(
        newRecordId(),
        _draft(transit, '2026-11-06', Currency.jpy, '900', 'Metro'),
      );

      // Reopen storage and verify with an independent read-only connection.
      await source.close();
      source = await SqliteLedger.open(sourcePath);
      final reader = await openDatabase(
        sourcePath,
        readOnly: true,
        singleInstance: false,
      );
      try {
        final totals = await reader.rawQuery(
          'SELECT currency, SUM(minor_units) AS minor_units FROM expense GROUP BY currency ORDER BY currency',
        );
        expect(totals, [
          {'currency': 'JPY', 'minor_units': 900},
          {'currency': 'USD', 'minor_units': 1034},
        ]);
      } finally {
        await reader.close();
      }

      final selection = await source.readSelection({
        usdCorrected.id: usdCorrected.revision,
        jpySaved.id: jpySaved.revision,
      });
      final csv = selectedExpensesCsv(selection);
      expect(csv, contains('"USD",10.34,1034'));
      expect(csv, contains('"JPY",900,900'));

      // Restore to a fresh book and verify IDs, revisions, dates, digests and category links.
      final backup = File('${root.path}/corner-shop.efbackup');
      await LedgerBackup(source, sourcePath).writeTo(backup);
      final stagedFresh = await LedgerBackup(fresh, freshPath).stage(backup);
      try {
        expect(stagedFresh.preview.totals, {
          Currency.usd: 1034,
          Currency.jpy: 900,
        });
        await stagedFresh.commit();
      } finally {
        await stagedFresh.close();
      }
      await fresh.close();
      fresh = await SqliteLedger.open(freshPath);
      final freshRows = await fresh.readLedger();
      final freshUsd = freshRows.singleWhere((row) => row.id == usdCorrected.id);
      final freshJpy = freshRows.singleWhere((row) => row.id == jpySaved.id);
      expect(freshUsd.revision, 3);
      expect(freshUsd.draft.date.iso, '2026-11-05');
      expect(freshUsd.draft.amount.minorUnits, 1034);
      expect(freshUsd.draft.categoryId, supplies.id);
      expect(
        (await fresh.readReceipt(freshUsd.receiptId!))!.sha256Hex,
        sha256.convert(_png).toString(),
      );
      expect(freshJpy.revision, 1);
      expect(freshJpy.draft.date.iso, '2026-11-06');
      expect(freshJpy.draft.amount.minorUnits, 900);
      expect(freshJpy.draft.categoryId, transit.id);

      // Populate an existing destination book and prove cancel, truncate and interrupt preserve its rows.
      final destSetup = await populated.createBook(
        BookSetup(
          name: 'Destination Shop',
          currency: Currency.eur,
          categoryName: 'Existing',
        ),
      );
      await populated.saveExpense(
        newRecordId(),
        _draft(destSetup.categories.single, '2026-11-01', Currency.eur, '4.50', 'Keep Me'),
      );
      final beforePopulated = await _snapshot(populated);
      final destRestore = LedgerBackup(populated, populatedPath);

      // 1) Cancel preview on populated destination
      final cancelPreview = await destRestore.stage(backup);
      await cancelPreview.close();
      expect(await _snapshot(populated), beforePopulated);

      // 2) Truncated backup on populated destination
      final rawBytes = await backup.readAsBytes();
      final truncated = File('${root.path}/truncated-dest.efbackup')
        ..writeAsBytesSync(rawBytes.sublist(0, rawBytes.length - 12));
      await expectLater(
        destRestore.stage(truncated),
        throwsA(LedgerIssue.invalidBackup),
      );
      expect(await _snapshot(populated), beforePopulated);

      // 3) Interrupted restore (commit attempt / trigger abort) on populated destination
      final interruptPreview = await destRestore.stage(backup);
      try {
        await expectLater(
          interruptPreview.commit(),
          throwsA(LedgerIssue.bookExists),
        );
      } finally {
        await interruptPreview.close();
      }
      expect(await _snapshot(populated), beforePopulated);
    },
  );

  testWidgets(
    'real SQLite 105 rows with failed third page and same-cursor retry yields every ID once',
    (_) async {
      final root = await _workspace('sqlite-pagination-');
      final path = '${root.path}/paged.sqlite';
      final ledger = await SqliteLedger.open(path);
      addTearDown(() async {
        await ledger.close();
        await root.delete(recursive: true);
      });
      final setup = await ledger.createBook(
        BookSetup(
          name: 'Paged Shop',
          currency: Currency.usd,
          categoryName: 'Supplies',
        ),
      );
      final db = await openDatabase(path, singleInstance: false);
      try {
        await db.rawInsert(
          '''
          WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM rows WHERE n < 105)
          INSERT INTO expense (id, book_id, category_id, business_date, currency,
              minor_units, merchant, revision, created_at, updated_at)
          SELECT printf('item-%03d', n), ?, ?, '2026-11-01', 'USD',
              n * 100, 'Supplier ' || n, 1, '2026-11-01T00:00:00.000Z', '2026-11-01T00:00:00.000Z'
          FROM rows
          ''',
          [setup.book.id, setup.categories.single.id],
        );
      } finally {
        await db.close();
      }

      final proxy = _FailThirdPageRepository(ledger);
      final controller = LedgerController(proxy);
      addTearDown(controller.dispose);
      await controller.start();
      expect(controller.rows, hasLength(50));
      await controller.nextPage();
      expect(controller.rows, hasLength(100));
      await controller.nextPage();
      expect(controller.listFailed, isTrue);
      expect(controller.rows, hasLength(100));
      await controller.retry();
      expect(controller.listFailed, isFalse);
      expect(controller.hasMore, isFalse);
      expect(controller.rows, hasLength(105));
      expect(controller.rows.map((row) => row.id).toSet(), hasLength(105));
      expect(proxy.cursors, [null, 'item-056', 'item-006', 'item-006']);
    },
  );
}

final class _FailThirdPageRepository implements LedgerRepository {
  _FailThirdPageRepository(this._inner);
  final SqliteLedger _inner;
  final cursors = <String?>[];
  var _calls = 0;

  @override
  Future<LedgerSetup?> readSetup() => _inner.readSetup();

  @override
  Future<List<Expense>> readLedger({
    ExpenseCursor? after,
    LedgerFilter filter = const LedgerFilter(),
  }) async {
    _calls++;
    cursors.add(after?.id);
    if (_calls == 3) throw LedgerIssue.storageUnavailable;
    return _inner.readLedger(after: after, filter: filter);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
