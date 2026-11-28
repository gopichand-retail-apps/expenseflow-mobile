import 'package:expenseflow/domain/ledger_values.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses dollars and euros as exact integer minor units', () {
    expect(Money.parse(Currency.usd, '12.34').minorUnits, 1234);
    expect(Money.parse(Currency.usd, ' 12.3 ').decimal, '12.30');
    expect(Money.parse(Currency.eur, '12').decimal, '12.00');
    expect(Money.parse(Currency.eur, '0.01').minorUnits, 1);
    expect(Money.parse(Currency.usd, '999999999.99').minorUnits, maxMinorUnits);
    expect(Money.parse(Currency.jpy, '1200').decimal, '1200');
  });

  test('rejects ambiguous, nonpositive and out-of-range amounts', () {
    for (final invalid in [
      '',
      '0',
      '0.00',
      '-1',
      '+1',
      '12,34',
      '1,000.00',
      '1e2',
      '.50',
      '1.',
      '1.001',
      '1000000000.00',
      '9999999999999999999999999999',
    ]) {
      expect(
        () => Money.parse(Currency.usd, invalid),
        throwsA(LedgerIssue.invalidAmount),
        reason: invalid,
      );
    }
    expect(
      () => Money.parse(Currency.jpy, '1.00'),
      throwsA(LedgerIssue.invalidAmount),
    );
  });

  test('validates calendar dates independently of the device time zone', () {
    expect(BusinessDate.parse('2024-02-29').iso, '2024-02-29');
    expect(
      BusinessDate.fromLocalDate(DateTime(2026, 11, 27, 23, 59)).iso,
      '2026-11-27',
    );
    for (final invalid in [
      '0000-01-01',
      '2025-02-29',
      '2024-04-31',
      '2024-13-01',
      '2026-2-12',
    ]) {
      expect(
        () => BusinessDate.parse(invalid),
        throwsA(LedgerIssue.invalidDate),
        reason: invalid,
      );
    }
  });

  test('bounds text and treats a whitespace-only note as absent', () {
    expect(requiredText(' café ', 4), 'café');
    expect(() => requiredText('    ', 4), throwsA(LedgerIssue.textRequired));
    expect(() => requiredText('hello', 4), throwsA(LedgerIssue.textTooLong));
    expect(optionalNote('  '), isNull);
    expect(() => optionalNote('x' * 501), throwsA(LedgerIssue.noteTooLong));
  });

  test('generates independent UUID v4 draft ids', () {
    final ids = List.generate(64, (_) => newRecordId());
    final version4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids.every(version4.hasMatch), isTrue);
  });
}
