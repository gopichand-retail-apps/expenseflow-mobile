import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:expenseflow/data/ledger_backup.dart';
import 'package:expenseflow/data/sqlite_ledger.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/domain/receipt.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('whole book with four 7 MiB receipts restores exactly', (
    _,
  ) async {
    final root = await Directory(await getDatabasesPath()).createTemp('large-');
    final sourcePath = '${root.path}/source.sqlite';
    final targetPath = '${root.path}/target.sqlite';
    final source = await SqliteLedger.open(sourcePath);
    var target = await SqliteLedger.open(targetPath);
    addTearDown(() async {
      await source.close();
      await target.close();
      await root.delete(recursive: true);
    });
    final setup = await source.createBook(
      BookSetup(
        name: 'Synthetic recovery',
        currency: Currency.usd,
        categoryName: 'Supplies',
      ),
    );
    final originals = <Expense>[];
    final hashes = <String>[];
    for (var index = 0; index < 4; index++) {
      final currency = Currency.values[index % Currency.values.length];
      final original = await source.saveExpense(
        newRecordId(),
        ExpenseDraft(
          date: BusinessDate.parse('2026-11-0${index + 1}'),
          amount: Money.fromMinorUnits(currency, 1234 + index),
          categoryId: setup.categories.single.id,
          merchant: 'Synthetic purchase ${index + 1}',
        ),
      );
      final image = await ReceiptImage.validate(largePng(index));
      originals.add(await source.changeReceipt(original, image));
      hashes.add(image.sha256Hex);
    }
    final file = File('${root.path}/large.efbackup');
    await LedgerBackup(source, sourcePath).writeTo(file);
    final staged = await LedgerBackup(target, targetPath).stage(file);
    try {
      expect(staged.preview.receiptCount, 4);
      expect(staged.preview.totals, {
        Currency.usd: 2471,
        Currency.eur: 1235,
        Currency.jpy: 1236,
      });
      // Make the native writer hit SQLITE_FULL before it can insert the images.
      final targetDb = await openDatabase(targetPath);
      final pages = Sqflite.firstIntValue(
        await targetDb.rawQuery('PRAGMA page_count'),
      )!;
      await targetDb.rawQuery('PRAGMA max_page_count = ${pages + 2}');
      await expectLater(
        staged.commit(),
        throwsA(LedgerIssue.storageUnavailable),
      );
      expect(await target.readSetup(), isNull);
      await targetDb.rawQuery('PRAGMA max_page_count = 1073741823');
      await staged.commit();
    } finally {
      await staged.close();
    }
    await target.close();
    target = await SqliteLedger.open(targetPath);
    expect((await target.readSetup())?.book.id, setup.book.id);
    final restored = await target.readSelection({
      for (final original in originals) original.id: original.revision,
    });
    for (final (index, original) in originals.indexed) {
      final row = restored.singleWhere((item) => item.id == original.id);
      expect(row.receiptId, original.receiptId);
      expect(row.draft.date.iso, original.draft.date.iso);
      expect(row.draft.categoryId, original.draft.categoryId);
      expect(row.draft.amount.minorUnits, original.draft.amount.minorUnits);
      expect(
        (await target.readReceipt(row.receiptId!))?.sha256Hex,
        hashes[index],
      );
    }
  });

  testWidgets('restores more than 50000 rows with a bounded snapshot', (
    _,
  ) async {
    final root = await Directory(await getDatabasesPath())
        .createTemp('many-rows-');
    final sourcePath = '${root.path}/source.sqlite';
    final targetPath = '${root.path}/target.sqlite';
    final source = await SqliteLedger.open(sourcePath);
    var target = await SqliteLedger.open(targetPath);
    addTearDown(() async {
      await source.close();
      await target.close();
      await root.delete(recursive: true);
    });
    final setup = await source.createBook(
      BookSetup(
        name: 'Large synthetic ledger',
        currency: Currency.usd,
        categoryName: 'Supplies',
      ),
    );
    final seed = await openDatabase(sourcePath);
    await seed.rawInsert(
      '''
      WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM rows WHERE n < 50017)
      INSERT INTO expense (id, book_id, category_id, business_date, currency,
          minor_units, merchant, revision, created_at, updated_at)
      SELECT 'synthetic-' || n, ?, ?, '2026-11-01', 'USD',
          n, 'Supplies', 1, '2026-11-01T00:00:00.000Z', '2026-11-01T00:00:00.000Z'
      FROM rows
    ''',
      [setup.book.id, setup.categories.single.id],
    );
    final file = File('${root.path}/many.efbackup');
    final export = Stopwatch()..start();
    await LedgerBackup(source, sourcePath).writeTo(file);
    final exportMs = export.elapsedMilliseconds;
    final restore = Stopwatch()..start();
    final staged = await LedgerBackup(target, targetPath).stage(file);
    try {
      expect(staged.preview.expenseCount, 50017);
      expect(staged.preview.totals, {Currency.usd: 1250875153});
      await staged.commit();
    } finally {
      await staged.close();
    }
    final restoreMs = restore.elapsedMilliseconds;
    await target.close();
    target = await SqliteLedger.open(targetPath);
    expect((await target.readSetup())?.book.id, setup.book.id);
    final reopened = await openDatabase(targetPath);
    final matched = await reopened.rawQuery(
      '''
      SELECT COUNT(*) FROM expense
      WHERE id = 'synthetic-' || minor_units AND minor_units BETWEEN 1 AND 50017
        AND book_id = ? AND category_id = ? AND business_date = '2026-11-01'
        AND currency = 'USD' AND merchant = 'Supplies' AND revision = 1
        AND note IS NULL AND created_at = '2026-11-01T00:00:00.000Z' AND updated_at = created_at
    ''',
      [setup.book.id, setup.categories.single.id],
    );
    expect(Sqflite.firstIntValue(matched), 50017);
    expect(
      Sqflite.firstIntValue(
        await reopened.rawQuery('SELECT COUNT(*) FROM expense'),
      ),
      50017,
    );
    final hash = await sha256.bind(file.openRead()).first;
    debugPrint(
      '50017 expenses, ${await file.length()} archive bytes, '
      'export ${exportMs}ms, validate and restore ${restoreMs}ms, SHA-256 $hash',
    );
  });
}

// Valid PNG with uncompressed scanlines and independently changing image bytes.
Uint8List largePng(int sample) {
  const width = 1536;
  const height = 1194;
  final scanlines = Uint8List((width * 4 + 1) * height);
  scanlines[1] = sample;
  final png = BytesBuilder(copy: false)..add([137, 80, 78, 71, 13, 10, 26, 10]);
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  void addChunk(String type, List<int> data) {
    png.add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List());
    final tag = ascii.encode(type);
    var crc = 0xffffffff;
    for (final bytes in [tag, data]) {
      for (final byte in bytes) {
        crc = _crcTable[(crc ^ byte) & 255] ^ (crc >>> 8);
      }
      png.add(bytes);
    }
    png.add((ByteData(4)..setUint32(0, crc ^ 0xffffffff)).buffer.asUint8List());
  }

  addChunk('IHDR', header.buffer.asUint8List());
  addChunk('IDAT', ZLibEncoder(level: 0).convert(scanlines));
  addChunk('IEND', const []);
  return png.takeBytes();
}

final _crcTable = List.generate(256, (index) {
  var crc = index;
  for (var bit = 0; bit < 8; bit++) {
    crc = (crc >>> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0);
  }
  return crc;
});
