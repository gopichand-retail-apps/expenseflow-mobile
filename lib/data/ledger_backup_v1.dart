import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'ledger_archive_rows.dart';
import 'ledger_backup_validation.dart';
import 'schema.dart';

const legacyBackupHeader = 'ExpenseFlow Backup 1\n';
const _maxBytes = 32 * 1024 * 1024;
const _maxRows = 50000;

Stream<ArchiveRow> readLegacyBackup(
  File file, {
  ArchiveProgress? progress,
}) async* {
  try {
    if (await file.length() > _maxBytes) throw LedgerIssue.fileTooLarge;
    final input = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (input.length + chunk.length > _maxBytes) {
        throw LedgerIssue.fileTooLarge;
      }
      input.add(chunk);
    }
    final bytes = input.takeBytes();
    final digestStart = legacyBackupHeader.length;
    final digestEnd = digestStart + 64;
    if (bytes.length <= digestEnd + 1 || bytes[digestEnd] != 10) {
      throw LedgerIssue.invalidBackup;
    }
    final expected = ascii.decode(bytes.sublist(digestStart, digestEnd));
    final payload = Uint8List.sublistView(bytes, digestEnd + 1);
    if (sha256.convert(payload).toString() != expected) {
      throw LedgerIssue.invalidBackup;
    }
    final manifest = backupObject(jsonDecode(utf8.decode(payload)), [
      'schema',
      'currencyExponents',
      'tables',
    ]);
    final schema = validateBackupMetadata(manifest, firstSchema: 1);
    final tables = ledgerTables.keys.where(
      (table) => schema >= 2 || table != 'receipt',
    );
    final records = backupObject(manifest['tables'], tables);
    final rowsByTable = <String, List<Object?>>{};
    var count = 0;
    for (final table in tables) {
      final rows = records[table];
      if (rows is! List<Object?>) throw LedgerIssue.invalidBackup;
      rowsByTable[table] = rows;
      count += rows.length;
      if (count > _maxRows) throw LedgerIssue.fileTooLarge;
    }
    if (rowsByTable['book']!.length != 1) throw LedgerIssue.invalidBackup;
    var done = 0;
    progress?.call(done, count);
    for (final table in tables) {
      for (final item in rowsByTable[table]!) {
        final row = backupObject(item, ledgerTables[table]!);
        if (table == 'receipt') {
          final encoded = row['data'];
          if (encoded is! String ||
              encoded.length > ((maxReceiptBytes + 2) ~/ 3) * 4) {
            throw LedgerIssue.invalidBackup;
          }
          row['data'] = base64Decode(encoded);
        }
        yield (table: table, fields: await validateBackupRow(table, row));
        done++;
        if (done % archiveBatchSize == 0 || table == 'receipt') {
          progress?.call(done, count);
        }
      }
    }
    progress?.call(done, count);
  } on FormatException {
    throw LedgerIssue.invalidBackup;
  }
}
