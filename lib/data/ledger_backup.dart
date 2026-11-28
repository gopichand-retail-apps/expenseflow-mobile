import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'private_path.dart';
import 'schema.dart';
import 'sqlite_ledger.dart';

const maxBackupBytes = 32 * 1024 * 1024;
const maxBackupRows = 50000;
const _maxReceiptPayload = 24 * 1024 * 1024 - 1024;
const _backupHeader = 'ExpenseFlow Backup 1\n';

typedef LedgerSnapshot = Map<String, List<Map<String, Object?>>>;

final class BackupPreview {
  const BackupPreview({
    required this.bookName,
    required this.currency,
    required this.categoryCount,
    required this.expenseCount,
    required this.receiptCount,
    required this.totals,
  });

  final String bookName;
  final Currency currency;
  final int categoryCount;
  final int expenseCount;
  final int receiptCount;
  final Map<Currency, int> totals;
}

final class LedgerBackup {
  const LedgerBackup(this.ledger, this.ledgerPath);

  final SqliteLedger ledger;
  final String ledgerPath;

  Future<void> writeTo(File file) async {
    final tables = await _snapshot(ledger);
    if (tables['book']!.isEmpty) throw LedgerIssue.noBook;
    final payload = utf8.encode(
      jsonEncode({
        'schema': ledgerSchemaVersion,
        'currencyExponents': {
          for (final currency in Currency.values)
            currency.code: currency.exponent,
        },
        'tables': {
          ...tables,
          'receipt': [
            for (final row in tables['receipt']!)
              {...row, 'data': base64Encode(row['data'] as Uint8List)},
          ],
        },
      }),
    );
    final header = ascii.encode('$_backupHeader${sha256.convert(payload)}\n');
    if (header.length + payload.length > maxBackupBytes) {
      throw LedgerIssue.fileTooLarge;
    }
    final output = file.openWrite();
    try {
      output.add(header);
      output.add(payload);
      await output.flush();
    } finally {
      await output.close();
    }
  }

  Future<StagedRestore> stage(File file) async {
    final directory = await privateTransferDirectory(ledgerPath);
    SqliteLedger? staging;
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > maxBackupBytes) {
          throw LedgerIssue.fileTooLarge;
        }
        bytes.add(chunk);
      }
      final tables = await _decode(bytes.takeBytes());
      staging = await SqliteLedger.open('${directory.path}/staging.sqlite');
      try {
        await staging.restoreSnapshot(tables);
      } on LedgerIssue catch (issue) {
        if (issue == LedgerIssue.storageUnavailable) {
          throw LedgerIssue.invalidBackup;
        }
        rethrow;
      }
      final book = (await staging.readSetup())!.book;
      final totals = <Currency, int>{};
      for (final row in tables['expense']!) {
        final currency = Currency.fromCode(row['currency'] as String);
        totals.update(
          currency,
          (total) => total + (row['minor_units'] as int),
          ifAbsent: () => row['minor_units'] as int,
        );
      }
      return StagedRestore._(
        ledger,
        staging,
        directory,
        BackupPreview(
          bookName: book.name,
          currency: book.currency,
          categoryCount: tables['category']!.length,
          expenseCount: tables['expense']!.length,
          receiptCount: tables['receipt']?.length ?? 0,
          totals: Map.unmodifiable(totals),
        ),
      );
    } catch (_) {
      try {
        await staging?.close();
      } finally {
        await directory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<LedgerSnapshot> _decode(Uint8List bytes) async {
    try {
      final versionEnd = bytes.indexOf(10);
      if (versionEnd < 0 || versionEnd > 64) throw LedgerIssue.invalidBackup;
      final version = ascii.decode(bytes.sublist(0, versionEnd + 1));
      if (version != _backupHeader) {
        throw version.startsWith('ExpenseFlow Backup ')
            ? LedgerIssue.unsupportedBackup
            : LedgerIssue.invalidBackup;
      }
      final digestEnd = versionEnd + 65;
      if (bytes.length <= digestEnd + 1 || bytes[digestEnd] != 10) {
        throw LedgerIssue.invalidBackup;
      }
      final expected = ascii.decode(bytes.sublist(versionEnd + 1, digestEnd));
      final payload = Uint8List.sublistView(bytes, digestEnd + 1);
      if (sha256.convert(payload).toString() != expected) {
        throw LedgerIssue.invalidBackup;
      }
      final data = _object(jsonDecode(utf8.decode(payload)), [
        'schema',
        'currencyExponents',
        'tables',
      ]);
      final schema = data['schema'];
      if (schema is! int) throw LedgerIssue.invalidBackup;
      if (schema < 1 || schema > ledgerSchemaVersion) {
        throw LedgerIssue.unsupportedBackup;
      }
      final exponents = _object(data['currencyExponents'], [
        for (final currency in Currency.values) currency.code,
      ]);
      for (final currency in Currency.values) {
        final exponent = exponents[currency.code];
        if (exponent is! int || exponent != currency.exponent) {
          throw LedgerIssue.invalidBackup;
        }
      }
      final schemaTables = ledgerTables.entries.where(
        (table) => schema >= 2 || table.key != 'receipt',
      );
      final raw = _object(
        data['tables'],
        schemaTables.map((table) => table.key),
      );
      final tables = <String, List<Map<String, Object?>>>{};
      var rowCount = 0;
      for (final table in schemaTables) {
        final rows = raw[table.key];
        if (rows is! List<Object?>) throw LedgerIssue.invalidBackup;
        rowCount += rows.length;
        if (rowCount > maxBackupRows) throw LedgerIssue.fileTooLarge;
        tables[table.key] = [
          for (final row in rows)
            await _validateRow(table.key, _object(row, table.value)),
        ];
      }
      if (tables['book']!.length != 1) throw LedgerIssue.invalidBackup;
      return tables;
    } on FormatException {
      throw LedgerIssue.invalidBackup;
    } on StateError {
      throw LedgerIssue.invalidBackup;
    } on LedgerIssue catch (issue) {
      if (issue == LedgerIssue.unsupportedBackup ||
          issue == LedgerIssue.fileTooLarge) {
        rethrow;
      }
      throw LedgerIssue.invalidBackup;
    }
  }
}

final class StagedRestore {
  StagedRestore._(this._target, this._staging, this._directory, this.preview);

  final SqliteLedger _target;
  final SqliteLedger _staging;
  final Directory _directory;
  final BackupPreview preview;

  Future<void> commit() async =>
      _target.restoreSnapshot(await _snapshot(_staging));

  Future<void> close() async {
    try {
      await _staging.close();
    } finally {
      await _directory.delete(recursive: true);
    }
  }
}

Future<LedgerSnapshot> _snapshot(SqliteLedger ledger) => ledger.snapshot(
  maxRows: maxBackupRows,
  maxReceiptPayload: _maxReceiptPayload,
);

Map<String, Object?> _object(Object? value, Iterable<String> fields) {
  if (value is! Map<String, Object?> ||
      value.length != fields.length ||
      !fields.every(value.containsKey)) {
    throw LedgerIssue.invalidBackup;
  }
  return value;
}

Future<Map<String, Object?>> _validateRow(
  String table,
  Map<String, Object?> row,
) async {
  _text(row['id'], 128);
  switch (table) {
    case 'book':
      if (row['singleton'] is! int ||
          row['singleton'] != 1 ||
          row['locale'] != 'en-US') {
        throw LedgerIssue.invalidBackup;
      }
      _text(row['name'], maxBookNameLength);
      _currency(row['currency']);
    case 'category':
      _text(row['book_id'], 128);
      final name = _text(row['name'], maxCategoryNameLength);
      final archived = row['archived'];
      if (row['normalized_name'] != normalizedCategoryName(name) ||
          archived is! int ||
          (archived != 0 && archived != 1)) {
        throw LedgerIssue.invalidBackup;
      }
    case 'expense':
      _text(row['book_id'], 128);
      _text(row['category_id'], 128);
      BusinessDate.parse(_text(row['business_date'], 10));
      final minor = row['minor_units'];
      final revision = row['revision'];
      if (minor is! int || revision is! int || revision < 1) {
        throw LedgerIssue.invalidBackup;
      }
      Money.fromMinorUnits(_currency(row['currency']), minor);
      _text(row['merchant'], maxMerchantLength);
      if (row['note'] != null) _text(row['note'], maxNoteLength);
      final created = _timestamp(row['created_at']);
      if (_timestamp(row['updated_at']).isBefore(created)) {
        throw LedgerIssue.invalidBackup;
      }
    case 'receipt':
      _text(row['expense_id'], 128);
      final encoded = row['data'];
      if (encoded is! String ||
          encoded.length > ((maxReceiptBytes + 2) ~/ 3) * 4) {
        throw LedgerIssue.invalidBackup;
      }
      final bytes = base64Decode(encoded);
      final receipt = await ReceiptImage.validate(bytes);
      if (row['mime'] != receipt.mime || row['sha256'] != receipt.sha256Hex) {
        throw LedgerIssue.invalidBackup;
      }
      return {...row, 'data': bytes};
  }
  return row;
}

String _text(Object? value, int maximum) {
  if (value is! String || requiredText(value, maximum) != value) {
    throw LedgerIssue.invalidBackup;
  }
  return value;
}

Currency _currency(Object? value) => Currency.fromCode(_text(value, 3));

DateTime _timestamp(Object? value) {
  final text = _text(value, 32);
  final parsed = DateTime.tryParse(text);
  if (parsed == null || !parsed.isUtc || parsed.toIso8601String() != text) {
    throw LedgerIssue.invalidBackup;
  }
  return parsed;
}
