import 'dart:typed_data';

import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'schema.dart';

final currencyExponents = Map<String, int>.unmodifiable({
  for (final currency in Currency.values) currency.code: currency.exponent,
});

int validateBackupMetadata(
  Map<String, Object?> manifest, {
  required int firstSchema,
}) {
  final schema = manifest['schema'];
  if (schema is! int) throw LedgerIssue.invalidBackup;
  if (schema < firstSchema || schema > ledgerSchemaVersion) {
    throw LedgerIssue.unsupportedBackup;
  }
  final exponents = backupObject(
    manifest['currencyExponents'],
    currencyExponents.keys,
  );
  for (final currency in Currency.values) {
    final exponent = exponents[currency.code];
    if (exponent is! int || exponent != currency.exponent) {
      throw LedgerIssue.invalidBackup;
    }
  }
  return schema;
}

Map<String, Object?> backupObject(Object? value, Iterable<String> fields) {
  if (value is! Map<String, Object?> ||
      value.length != fields.length ||
      !fields.every(value.containsKey)) {
    throw LedgerIssue.invalidBackup;
  }
  return value;
}

Future<Map<String, Object?>> validateBackupRow(
  String table,
  Map<String, Object?> row,
) async {
  try {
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
        _expense(row);
      case 'receipt':
        _text(row['expense_id'], 128);
        final data = row['data'];
        if (data is! Uint8List) throw LedgerIssue.invalidBackup;
        final receipt = await ReceiptImage.validate(data);
        if (row['mime'] != receipt.mime || row['sha256'] != receipt.sha256Hex) {
          throw LedgerIssue.invalidBackup;
        }
    }
    return row;
  } on LedgerIssue {
    throw LedgerIssue.invalidBackup;
  } on StateError {
    throw LedgerIssue.invalidBackup;
  }
}

void _expense(Map<String, Object?> row) {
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
