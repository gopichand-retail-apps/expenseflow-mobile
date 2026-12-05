import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:expenseflow/data/ledger_archive_format.dart';
import 'package:expenseflow/data/ledger_archive_rows.dart';
import 'package:expenseflow/data/ledger_backup_v1.dart';
import 'package:expenseflow/data/ledger_backup_validation.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);

final _bookRow = <String, Object?>{
  'id': 'book-1',
  'singleton': 1,
  'name': 'Corner Shop',
  'currency': 'USD',
  'locale': 'en-US',
};

final _categoryRow = <String, Object?>{
  'id': 'cat-1',
  'book_id': 'book-1',
  'name': 'Supplies',
  'normalized_name': 'supplies',
  'archived': 0,
};

final _expenseRow = <String, Object?>{
  'id': 'exp-1',
  'book_id': 'book-1',
  'category_id': 'cat-1',
  'business_date': '2026-11-12',
  'currency': 'USD',
  'minor_units': 1034,
  'merchant': 'Paper Co',
  'note': 'Box',
  'revision': 2,
  'created_at': '2026-11-12T10:00:00.000Z',
  'updated_at': '2026-11-12T11:00:00.000Z',
};

Map<String, Object?> _receiptRow([Uint8List? bytes, String? digest]) {
  final data = bytes ?? _png;
  return {
    'id': 'rec-1',
    'expense_id': 'exp-1',
    'mime': 'image/png',
    'sha256': digest ?? sha256.convert(data).toString(),
    'data': data,
  };
}

final class _MemoryArchiveRows implements ArchiveRows {
  _MemoryArchiveRows(this.rows);
  final List<ArchiveRow> rows;

  @override
  Future<Map<String, int>> counts() async => {
    for (final table in ['book', 'category', 'expense', 'receipt'])
      table: rows.where((row) => row.table == table).length,
  };

  @override
  Stream<ArchiveRow> read({ArchiveProgress? progress, int? total}) async* {
    var done = 0;
    final expected = total ?? rows.length;
    progress?.call(0, expected);
    for (final row in rows) {
      yield row;
      done++;
      progress?.call(done, expected);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('writes and reads V2 archive with receipt and detects truncation/tamper', () async {
    final root = await Directory.systemTemp.createTemp('ef-codec-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/valid.efbackup');
    final progressEvents = <(int, int)>[];
    await writeArchive(
      file,
      _MemoryArchiveRows([
        (table: 'book', fields: _bookRow),
        (table: 'category', fields: _categoryRow),
        (table: 'expense', fields: _expenseRow),
        (table: 'receipt', fields: _receiptRow()),
      ]),
      progress: (done, total) => progressEvents.add((done, total)),
    );
    expect(progressEvents.first, (0, 4));
    expect(progressEvents.last, (4, 4));

    final readRows = await readArchive(file).toList();
    expect(readRows.map((row) => row.table), [
      'book',
      'category',
      'expense',
      'receipt',
    ]);
    expect(readRows.last.fields['data'], _png);

    final validBytes = await file.readAsBytes();
    // Truncated by 1 byte
    final truncated = File('${root.path}/truncated.efbackup')
      ..writeAsBytesSync(validBytes.sublist(0, validBytes.length - 1));
    await expectLater(
      readArchive(truncated).toList(),
      throwsA(LedgerIssue.invalidBackup),
    );

    // Trailing extra byte after valid 32-byte digest
    final trailing = File('${root.path}/trailing.efbackup')
      ..writeAsBytesSync([...validBytes, 0]);
    await expectLater(
      readArchive(trailing).toList(),
      throwsA(LedgerIssue.invalidBackup),
    );

    // Bit-flipped digest
    final tampered = Uint8List.fromList(validBytes);
    tampered[tampered.length - 1] ^= 1;
    final damaged = File('${root.path}/damaged.efbackup')
      ..writeAsBytesSync(tampered);
    await expectLater(
      readArchive(damaged).toList(),
      throwsA(LedgerIssue.invalidBackup),
    );
  });

  test('validates V1 legacy backup and enforces limits and row invariants', () async {
    final root = await Directory.systemTemp.createTemp('ef-v1-');
    addTearDown(() => root.delete(recursive: true));

    final payload = jsonEncode({
      'schema': 2,
      'currencyExponents': {'USD': 2, 'EUR': 2, 'JPY': 0},
      'tables': {
        'book': [_bookRow],
        'category': [_categoryRow],
        'expense': [_expenseRow],
        'receipt': [
          {
            ..._receiptRow()..remove('data'),
            'data': base64Encode(_png),
          },
        ],
      },
    });
    final v1 = File('${root.path}/v1.efbackup')
      ..writeAsStringSync(
        'ExpenseFlow Backup 1\n${sha256.convert(utf8.encode(payload))}\n$payload',
      );
    final rows = await readLegacyBackup(v1).toList();
    expect(rows.length, 4);

    // Unsupported schema 3
    expect(
      () => validateBackupMetadata({
        'schema': 3,
        'currencyExponents': {'USD': 2, 'EUR': 2, 'JPY': 0},
      }, firstSchema: 1),
      throwsA(LedgerIssue.unsupportedBackup),
    );

    // Currency exponent mismatch
    expect(
      () => validateBackupMetadata({
        'schema': 2,
        'currencyExponents': {'USD': 3, 'EUR': 2, 'JPY': 0},
      }, firstSchema: 2),
      throwsA(LedgerIssue.invalidBackup),
    );

    // Untrimmed text / invalid timestamp / receipt digest mismatch
    await expectLater(
      validateBackupRow('expense', {..._expenseRow, 'merchant': ' Paper Co '}),
      throwsA(LedgerIssue.invalidBackup),
    );
    await expectLater(
      validateBackupRow('expense', {
        ..._expenseRow,
        'updated_at': '2026-11-12T09:00:00.000Z',
      }),
      throwsA(LedgerIssue.invalidBackup),
    );
    await expectLater(
      validateBackupRow('receipt', _receiptRow(_png, '0' * 64)),
      throwsA(LedgerIssue.invalidBackup),
    );
  });
}
