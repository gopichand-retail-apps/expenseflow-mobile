import 'dart:math';

enum LedgerIssue implements Exception {
  textRequired,
  textTooLong,
  invalidDate,
  invalidMonth,
  invalidAmount,
  noteTooLong,
  bookExists,
  noBook,
  categoryUnavailable,
  saveConflict,
  storageUnavailable,
  invalidBackup,
  unsupportedBackup,
  fileTooLarge,
  fileUnavailable,
  staleExpense,
  categoryDuplicate,
  categoryChanged,
  invalidReceipt,
  missingReceipt,
}

enum Currency {
  usd('USD', 2),
  eur('EUR', 2),
  jpy('JPY', 0);

  const Currency(this.code, this.exponent);
  final String code;
  final int exponent;

  static Currency fromCode(String code) =>
      values.firstWhere((currency) => currency.code == code);
}

const maxMinorUnits = 99999999999;
const maxBookNameLength = 80;
const maxCategoryNameLength = 60;
const maxMerchantLength = 120;
const maxNoteLength = 500;

final class BusinessDate {
  const BusinessDate._(this.iso);
  final String iso;

  static final _pattern = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$');

  factory BusinessDate.parse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) throw LedgerIssue.invalidDate;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final date = DateTime.utc(year, month, day);
    if (year < 1 ||
        date.year != year ||
        date.month != month ||
        date.day != day) {
      throw LedgerIssue.invalidDate;
    }
    return BusinessDate._(text);
  }

  factory BusinessDate.fromLocalDate(DateTime date) => BusinessDate.parse(
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}',
  );
}

final class Money {
  const Money._(this.currency, this.minorUnits);

  final Currency currency;
  final int minorUnits;

  static final _decimal = RegExp(r'^([0-9]{1,11})(?:\.([0-9]{1,2}))?$');

  factory Money.fromMinorUnits(Currency currency, int minorUnits) {
    if (minorUnits < 1 || minorUnits > maxMinorUnits) {
      throw LedgerIssue.invalidAmount;
    }
    return Money._(currency, minorUnits);
  }

  factory Money.parse(Currency currency, String input) {
    final match = _decimal.firstMatch(input.trim());
    if (match == null) throw LedgerIssue.invalidAmount;
    final fraction = match[2] ?? '';
    if (fraction.length > currency.exponent) throw LedgerIssue.invalidAmount;
    final whole = int.parse(match[1]!);
    final scale = currency.exponent == 0 ? 1 : 100;
    final remainder = int.tryParse(fraction.padRight(currency.exponent, '0'));
    return Money.fromMinorUnits(currency, whole * scale + (remainder ?? 0));
  }

  String get decimal => decimalMinorUnits(currency, minorUnits);
}

String decimalMinorUnits(Currency currency, int minorUnits) {
  if (currency.exponent == 0) return minorUnits.toString();
  final fraction = (minorUnits % 100).toString().padLeft(2, '0');
  return '${minorUnits ~/ 100}.$fraction';
}

String requiredText(String raw, int maxLength) {
  final text = raw.trim();
  if (text.isEmpty) throw LedgerIssue.textRequired;
  if (text.runes.length > maxLength || text.contains('\u0000')) {
    throw LedgerIssue.textTooLong;
  }
  return text;
}

String? optionalNote(String raw) {
  final note = raw.trim();
  if (note.isEmpty) return null;
  if (note.runes.length > maxNoteLength || note.contains('\u0000')) {
    throw LedgerIssue.noteTooLong;
  }
  return note;
}

String normalizedCategoryName(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

final _random = Random.secure();

/// Keeps retries tied to the draft.
String newRecordId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
