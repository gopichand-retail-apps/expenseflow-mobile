import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../domain/ledger_values.dart';
import 'schema.dart';

typedef ArchiveRow = ({String table, Map<String, Object?> fields});
typedef ArchiveProgress = void Function(int done, int total);

// Keep both SQLite queries and SQL channel messages small, even with long notes.
const archiveBatchSize = 128;
const _receiptChunkSize = 256 * 1024;

final class ArchiveRows {
  const ArchiveRows(this._transaction);
  final Transaction _transaction;

  Future<Map<String, int>> counts() async => {
    for (final table in ledgerTables.keys)
      table: Sqflite.firstIntValue(
        await _transaction.rawQuery('SELECT COUNT(*) FROM $table'),
      )!,
  };

  Stream<ArchiveRow> read({ArchiveProgress? progress, int? total}) async* {
    var done = 0;
    if (progress != null) progress(0, total!);
    for (final table in ledgerTables.keys) {
      String? lastId;
      while (true) {
        final rows = await _transaction.query(
          table,
          columns: table == 'receipt'
              ? ['id', 'expense_id', 'mime', 'sha256', 'length(data) AS size']
              : ledgerTables[table],
          where: lastId == null ? null : 'id > ?',
          whereArgs: lastId == null ? null : [lastId],
          orderBy: 'id',
          limit: archiveBatchSize,
        );
        for (final row in rows) {
          lastId = row['id'] as String;
          final fields = table == 'receipt' ? await _receipt(row, lastId) : row;
          yield (table: table, fields: fields);
          done++;
          if (progress != null &&
              (done % archiveBatchSize == 0 || table == 'receipt')) {
            progress(done, total!);
          }
        }
        if (rows.length < archiveBatchSize) break;
      }
    }
    if (progress != null) progress(done, total!);
  }

  Future<Map<String, Object?>> _receipt(
    Map<String, Object?> row,
    String id,
  ) async {
    final bytes = Uint8List(row['size'] as int);
    await for (final chunk in receiptChunks(_transaction, id, bytes.length)) {
      bytes.setRange(
        chunk.offset,
        chunk.offset + chunk.data.length,
        chunk.data,
      );
    }
    return {...row}
      ..remove('size')
      ..['data'] = bytes;
  }
}

Stream<({int offset, Uint8List data})> receiptChunks(
  DatabaseExecutor db,
  String id,
  int length,
) async* {
  for (var offset = 0; offset < length; offset += _receiptChunkSize) {
    final rows = await db.rawQuery(
      'SELECT substr(data, ?, ?) AS chunk FROM receipt WHERE id = ?',
      [offset + 1, _receiptChunkSize, id],
    );
    if (rows.isEmpty) throw LedgerIssue.missingReceipt;
    final data = rows.single['chunk'] as Uint8List;
    final remaining = length - offset;
    if (data.length !=
        (remaining < _receiptChunkSize ? remaining : _receiptChunkSize)) {
      throw LedgerIssue.invalidReceipt;
    }
    yield (offset: offset, data: data);
  }
}

Future<void> insertArchiveRows(
  Transaction transaction,
  Stream<ArchiveRow> rows,
) async {
  var batch = transaction.batch();
  await for (final row in rows) {
    if (row.table == 'receipt') {
      if (batch.length > 0) await batch.commit(noResult: true);
      batch = transaction.batch();
      await transaction.insert(row.table, row.fields);
      continue;
    }
    batch.insert(row.table, row.fields);
    if (batch.length == archiveBatchSize) {
      await batch.commit(noResult: true);
      batch = transaction.batch();
    }
  }
  if (batch.length > 0) await batch.commit(noResult: true);
}
