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

  testWidgets(
    'switching currency from USD decimal to JPY retains text and focuses error',
    (tester) async {
      await _mount(tester, (_, _) async {
        fail('Invalid JPY decimal reached repository');
      });
      await _fill(tester, '12.34');
      await tester.tap(find.text('USD'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JPY').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save on this device'));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a positive amount in the format shown.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(_field('Amount (JPY)')).focusNode!.hasFocus,
        isTrue,
      );
      expect(find.text('12.34'), findsOneWidget);
    },
  );

  testWidgets(
    'editing expense preserves archived category, requires confirmation and guards discard',
    (tester) async {
      final previous = Expense(
        id: 'exp-edit',
        draft: ExpenseDraft(
          date: BusinessDate.parse('2026-11-10'),
          amount: Money.parse(Currency.usd, '12.34'),
          categoryId: 'archived-cat',
          merchant: 'Old Merchant',
          note: 'Initial note',
        ),
        categoryName: 'Archived Travel',
        revision: 1,
        createdAt: DateTime.utc(2026, 11, 10),
      );
      ExpenseDraft? committed;
      final catalog = LedgerCopy.decode(
        File('public/expenseflow.model.json').readAsStringSync(),
      );
      await tester.pumpWidget(
        CopyScope(
          copy: catalog,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<Expense>(
                    MaterialPageRoute(
                      builder: (_) => ExpenseFormPage(
                        setup: _setup,
                        previous: previous,
                        save: (_, draft) async {
                          committed = draft;
                          return Expense(
                            id: previous.id,
                            draft: draft,
                            categoryName: previous.categoryName,
                            revision: 2,
                            createdAt: previous.createdAt,
                          );
                        },
                      ),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Edit expense'), findsOneWidget);
      expect(find.text('Archived Travel'), findsOneWidget);

      await tester.enterText(_field('Amount (USD)'), '10.34');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard this draft?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('10.34'), findsOneWidget);

      await tester.tap(find.text('Save on this device'));
      await tester.pumpAndSettle();
      expect(find.text('Save these changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(committed, isNull);

      await tester.tap(find.text('Save on this device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save correction'));
      await tester.pumpAndSettle();
      expect(committed?.amount.minorUnits, 1034);
      expect(committed?.categoryId, 'archived-cat');
      expect(find.text('Open'), findsOneWidget);
    },
  );
}
