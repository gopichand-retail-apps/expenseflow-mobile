import 'dart:io';

import 'package:expenseflow/data/sqlite_ledger.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/ui/copy.dart';
import 'package:expenseflow/ui/expense_form.dart';
import 'package:expenseflow/ui/ledger_controller.dart';
import 'package:expenseflow/ui/ledger_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'review and CSV agree across pages and show selection outside the filter',
    (tester) async {
      final (ledger, path, setup) = await _book();
      final travel = setup.categories.single;
      await ledger.saveCategory('Paper');
      final paper = (await ledger.readCategories()).first;
      for (var index = 0; index < 55; index++) {
        await ledger.saveExpense(
          'nov-${index.toString().padLeft(2, '0')}',
          _draft(travel, '11', Currency.usd),
        );
      }
      await ledger.saveExpense('nov-eur', _draft(travel, '11', Currency.eur));
      await ledger.saveExpense(
        'nov-other-category',
        _draft(paper, '11', Currency.usd),
      );
      await ledger.saveExpense(
        'nov-other-merchant',
        _draft(travel, '11', Currency.usd, merchant: 'Other'),
      );
      final october = await ledger.saveExpense(
        'oct-eur',
        _draft(travel, '10', Currency.eur),
      );
      await ledger.saveCategory(travel.name, previous: travel, archived: true);
      final controller = await _showLedger(tester, ledger, path);
      controller.toggleSelection(october);
      await tester.pump();

      await tester.tap(find.byTooltip('Monthly review'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '2026-11');
      await tester.enterText(find.byType(TextFormField).at(1), '  paPER  ');
      await tester.tap(find.text('Apply filters'));
      await _until(tester, find.text('View all USD expenses'));
      expect(find.text('USD 69.44'), findsOneWidget); // 56 × 124 minor units.
      await tester.ensureVisible(find.textContaining('USD 68.20\n'));
      await tester.tap(find.textContaining('USD 68.20\n'));
      await _until(tester, find.text('Export filtered month and currency'));
      await tester.pumpAndSettle();
      expect(controller.scope.category?.id, travel.id);
      expect(controller.scope.merchant, 'paPER');
      expect(controller.rows.length, 50);
      expect(controller.hasMore, isTrue);

      await tester.tap(find.text('Export filtered month and currency'));
      await _until(
        tester,
        find.text('Export this filtered month and currency?'),
      );
      expect(find.textContaining('55 expenses.'), findsOneWidget);
      expect(find.text('USD 68.20'), findsOneWidget);
      expect(
        find.textContaining('Receipt images are excluded.'),
        findsOneWidget,
      );
      final periodCsv = await _preparedCsv(path);
      final rows = periodCsv.trimRight().split('\r\n');
      expect(
        rows.first,
        'id,business_date,merchant,category,currency,amount,minor_units,note',
      );
      expect(rows.skip(1).map((row) => row.split(',').first), [
        for (var i = 54; i >= 0; i--) '"nov-${i.toString().padLeft(2, '0')}"',
      ]);
      expect(
        rows.skip(1).fold(0, (sum, row) => sum + int.parse(row.split(',')[6])),
        6820,
      );
      expect(periodCsv, contains('"\'=Paper Supplies","Travel","USD"'));

      await tester.tap(find.text('Cancel').hitTestable());
      final manualExport = find.byWidgetPredicate(
        (widget) =>
            widget is OutlinedButton &&
            widget.onPressed != null &&
            widget.child is Text &&
            (widget.child as Text).data == 'Export selected (1)',
      );
      await _until(tester, manualExport.hitTestable());
      expect(find.text('CSV saved'), findsNothing);
      await tester.tap(manualExport);
      await _until(tester, find.text('Export selected expenses?'));
      expect(
        find.text('Selected expenses outside the visible filter: 1'),
        findsOneWidget,
      );
      expect(find.text('EUR outside the filter: 1'), findsOneWidget);
      expect(find.text('EUR 1.24'), findsOneWidget);
      final manualCsv = await _preparedCsv(path);
      expect(manualCsv, contains('"oct-eur","2026-10-10"'));
      expect(manualCsv, isNot(contains('nov-')));
      await tester.tap(find.text('Cancel').hitTestable());
      await _until(tester, manualExport.hitTestable());
    },
  );

  testWidgets(
    'archiving the final category gives a direct route back to recording',
    (tester) async {
      final (ledger, path, setup) = await _book();
      final travel = setup.categories.single;
      final old = await ledger.saveExpense(
        'archived-purchase',
        _draft(travel, '11', Currency.usd),
      );
      await _showLedger(tester, ledger, path);
      await tester.tap(find.byTooltip('Categories'));
      await _until(tester, find.byTooltip('Archive category'));
      await tester.tap(find.byTooltip('Archive category'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive category'));
      await _until(tester, find.byTooltip('Reactivate category'));
      await tester.pageBack();
      await _until(tester, find.text('Add or reactivate a category'));
      expect(
        find.text('Add or reactivate a category to record your next expense.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Add or reactivate a category'));
      await _until(tester, find.text('Add category'));
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Paper');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Save on this device'),
      );
      await _until(tester, find.text('Continue to record expense'));
      await tester.tap(find.text('Continue to record expense'));
      await _until(tester, find.byType(ExpenseFormPage));
      final inputs = find.byType(TextFormField);
      await tester.enterText(inputs.at(0), '2.50');
      await tester.enterText(inputs.at(1), '2026-11-15');
      await tester.enterText(inputs.at(2), 'New merchant');
      await tester.tap(find.text('Save on this device'));
      await _until(tester, find.text('Saved on this device'));
      await tester.pumpWidget(const SizedBox.shrink());
      await ledger.close();
      final reopened = await SqliteLedger.open(path);
      try {
        final totals = await reopened.review(LedgerPeriod('2026-11'));
        expect(
          totals.map(
            (total) => (
              total.category.name,
              total.category.archived,
              total.minorUnits,
            ),
          ),
          [('Paper', false, 250), ('Travel', true, 124)],
        );
        expect(
          (await reopened.readSelection({old.id: old.revision}))
              .single
              .draft
              .categoryId,
          travel.id,
        );
      } finally {
        await reopened.close();
      }
    },
  );
}

ExpenseDraft _draft(
  Category category,
  String month,
  Currency currency, {
  String merchant = '=Paper Supplies',
}) => ExpenseDraft(
  date: BusinessDate.parse('2026-$month-10'),
  amount: Money.fromMinorUnits(currency, 124),
  categoryId: category.id,
  merchant: merchant,
);

Future<(SqliteLedger, String, LedgerSetup)> _book() async {
  final root = await Directory(await getDatabasesPath())
      .createTemp('month-end-');
  final path = '${root.path}/ledger.sqlite';
  final ledger = await SqliteLedger.open(path);
  addTearDown(() async {
    await ledger.close();
    await root.delete(recursive: true);
  });
  final setup = await ledger.createBook(
    BookSetup(
      name: 'Synthetic month end',
      currency: Currency.usd,
      categoryName: 'Travel',
    ),
  );
  return (ledger, path, setup);
}

Future<LedgerController> _showLedger(
  WidgetTester tester,
  SqliteLedger ledger,
  String path,
) async {
  final controller = LedgerController(ledger);
  addTearDown(controller.dispose);
  await controller.start();
  final copy = LedgerCopy.decode(
    await rootBundle.loadString('public/expenseflow.model.json'),
  );
  await tester.pumpWidget(
    CopyScope(
      copy: copy,
      child: MaterialApp(
        home: ListenableBuilder(
          listenable: controller,
          builder: (_, _) =>
              LedgerPage(controller, ledgerPath: path, onRecovery: () {}),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    finder,
    findsOneWidget,
    reason:
        'Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().toList()}',
  );
  // A progress indicator may remain active behind the export confirmation.
  await tester.pump(const Duration(milliseconds: 350));
}

Future<String> _preparedCsv(String ledgerPath) async {
  final transferRoot = Directory(
    '${File(ledgerPath).parent.path}/expenseflow-transfer',
  );
  final staged = await transferRoot
      .list(recursive: true)
      .where((entry) => entry is File && entry.path.endsWith('.csv'))
      .single;
  return File(staged.path).readAsString();
}
