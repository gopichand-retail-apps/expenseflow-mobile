import 'dart:io';

import 'package:expenseflow/ui/copy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('public/expenseflow.model.json').readAsStringSync();

  test('bundled messages cover every key and named placeholder', () {
    final copy = LedgerCopy.decode(source);
    expect(
      copy.text(Copy.expenseAmount, {'currency': 'USD', 'amount': '12.34'}),
      'USD 12.34',
    );
    expect(copy.text(Copy.amount, {'currency': 'JPY'}), 'Amount (JPY)');
  });

  test(
    'rejects an unsupported catalog, missing message or changed placeholder',
    () {
      for (final malformed in [
        source.replaceFirst('"version": 1', '"version": 2'),
        source.replaceFirst('"createBook"', '"unknownKey"'),
        source.replaceAll('{currency}', '{unknown}'),
      ]) {
        expect(() => LedgerCopy.decode(malformed), throwsFormatException);
      }
    },
  );
}
