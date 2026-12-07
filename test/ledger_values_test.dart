import 'dart:convert';
import 'dart:typed_data';

import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/domain/receipt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

  test('validates calendar months and literal merchant filtering', () {
    expect(LedgerPeriod('2026-11').first, '2026-11-01');
    expect(LedgerPeriod('2026-11').last, '2026-11-31');
    for (final invalid in [
      '',
      '2026',
      '2026-00',
      '2026-13',
      '0000-11',
      '2026-2',
      '2026-11-01',
    ]) {
      expect(
        () => LedgerPeriod(invalid),
        throwsA(LedgerIssue.invalidMonth),
        reason: invalid,
      );
    }

    final expense = Expense(
      id: 'exp-1',
      draft: ExpenseDraft(
        date: BusinessDate.parse('2026-11-15'),
        amount: Money.parse(Currency.jpy, '900'),
        categoryId: 'cat-1',
        merchant: '100% Paper Supply',
      ),
      categoryName: 'Supplies',
      revision: 1,
      createdAt: DateTime.utc(2026, 11, 15),
    );
    expect(
      LedgerFilter(
        period: LedgerPeriod('2026-11'),
        currency: Currency.jpy,
        merchant: '% paper',
      ).includes(expense),
      isTrue,
    );
    expect(
      LedgerFilter(
        period: LedgerPeriod('2026-10'),
        currency: Currency.jpy,
      ).includes(expense),
      isFalse,
    );
  });

  test('validates receipt signatures, bounds and malformed headers', () async {
    final validPng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final validated = await ReceiptImage.validate(validPng);
    expect(validated.mime, 'image/png');
    expect(validated.sha256Hex, hasLength(64));

    await expectLater(
      ReceiptImage.validate(Uint8List(maxReceiptBytes + 1)),
      throwsA(LedgerIssue.fileTooLarge),
    );
    await expectLater(
      ReceiptImage.validate(Uint8List.fromList([1, 2, 3, 4])),
      throwsA(LedgerIssue.invalidReceipt),
    );
    // 0-width PNG header (IHDR with width=0, height=1)
    final zeroWidthPng = Uint8List.fromList(validPng);
    zeroWidthPng[19] = 0;
    await expectLater(
      ReceiptImage.validate(zeroWidthPng),
      throwsA(LedgerIssue.invalidReceipt),
    );
    // Oversized 5000x5000 PNG header (> 16 megapixels)
    final hugeHeaderPng = Uint8List.fromList(validPng);
    ByteData.sublistView(hugeHeaderPng, 16, 24)
      ..setUint32(0, 5000)
      ..setUint32(4, 5000);
    await expectLater(
      ReceiptImage.validate(hugeHeaderPng),
      throwsA(LedgerIssue.invalidReceipt),
    );
    // Extreme 65536x65536 dimensions guard
    final extremeHeaderPng = Uint8List.fromList(validPng);
    ByteData.sublistView(extremeHeaderPng, 16, 24)
      ..setUint32(0, 0x10000000)
      ..setUint32(4, 0x10000000);
    await expectLater(
      ReceiptImage.validate(extremeHeaderPng),
      throwsA(LedgerIssue.invalidReceipt),
    );
  });
}
