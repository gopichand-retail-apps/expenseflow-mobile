import 'dart:async';
import 'dart:io';

import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/ui/copy.dart';
import 'package:expenseflow/ui/expense_form.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final _setup = LedgerSetup(
  const Book(id: 'book', name: 'Test book', currency: Currency.usd),
  const [Category(id: 'supplies', name: 'Supplies')],
);

Future<void> _mount(
  WidgetTester tester,
  Future<Expense> Function(String, ExpenseDraft) save,
) async {
  final catalog = LedgerCopy.decode(
    File('public/expenseflow.model.json').readAsStringSync(),
  );
  await tester.pumpWidget(
    CopyScope(
      copy: catalog,
      child: MaterialApp(
        home: ExpenseFormPage(setup: _setup, save: save),
      ),
    ),
  );
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _fill(WidgetTester tester, String amount) async {
  await tester.enterText(_field('Amount (USD)'), amount);
  final merchant = _field('Merchant');
  await tester.ensureVisible(merchant);
  await tester.enterText(merchant, 'Synthetic Supply');
  await tester.pump();
}

void main() {
  testWidgets(
    'invalid amount retains input, focuses the amount and skips save',
    (tester) async {
      await _mount(tester, (_, _) async {
        fail('Invalid amount reached the repository');
      });
      await _fill(tester, '1.234');
      await tester.tap(find.text('Save on this device'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a positive amount in the format shown.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(_field('Amount (USD)')).focusNode!.hasFocus,
        isTrue,
      );
      expect(find.text('Synthetic Supply'), findsOneWidget);
    },
  );

  testWidgets(
    'rapid taps call save once and retry keeps the draft id and fields',
    (tester) async {
      final ids = <String>[];
      final attempts = <ExpenseDraft>[];
      var pending = Completer<Expense>();
      await _mount(tester, (id, draft) {
        ids.add(id);
        attempts.add(draft);
        return pending.future;
      });
      await _fill(tester, '12.34');
      final save = find.text('Save on this device');
      await tester.tap(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(ids, hasLength(1));
      expect(find.text('Saving…'), findsOneWidget);
      pending.completeError(LedgerIssue.storageUnavailable);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Your entries are still here'),
        findsOneWidget,
      );
      expect(find.text('12.34'), findsOneWidget);
      expect(find.text('Synthetic Supply'), findsOneWidget);
      pending = Completer<Expense>();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(ids, [ids.first, ids.first]);
      expect(attempts.map((draft) => draft.amount.minorUnits), [1234, 1234]);
      pending.completeError(LedgerIssue.storageUnavailable);
      await tester.pumpAndSettle();
    },
  );
}
