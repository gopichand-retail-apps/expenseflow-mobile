import 'dart:io';

import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/ui/copy.dart';
import 'package:expenseflow/ui/ledger_controller.dart';
import 'package:expenseflow/ui/ledger_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('retry after 100 expenses requests the same failed cursor', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 16000);
    addTearDown(tester.view.reset);
    final repository = _Ledger();
    final controller = LedgerController(repository);
    addTearDown(controller.dispose);
    await controller.start();
    await tester.pumpWidget(
      CopyScope(
        copy: LedgerCopy.decode(
          File('public/expenseflow.model.json').readAsStringSync(),
        ),
        child: MaterialApp(
          home: ListenableBuilder(
            listenable: controller,
            builder: (_, _) =>
                LedgerPage(controller, ledgerPath: '', onRecovery: () {}),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Load earlier expenses'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load earlier expenses'));
    await tester.pumpAndSettle();
    expect(controller.rows.length, 100);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(repository.cursors, [null, '50', '100', '100']);
    expect(
      controller.rows.map((row) => row.id),
      List.generate(105, (index) => '${index + 1}'),
    );
  });
}

final class _Ledger implements LedgerRepository {
  final cursors = <String?>[];
  final rows = List.generate(
    105,
    (index) => Expense(
      id: '${index + 1}',
      draft: ExpenseDraft(
        date: BusinessDate.parse('2026-11-28'),
        amount: Money.parse(Currency.usd, '1.00'),
        categoryId: 'c',
        merchant: 'Supplies ${index + 1}',
      ),
      categoryName: 'Supplies',
      revision: 1,
      createdAt: DateTime.utc(2026, 11, 28),
    ),
  );

  @override
  Future<LedgerSetup?> readSetup() async => LedgerSetup(
    const Book(id: 'b', name: 'Synthetic book', currency: Currency.usd),
    const [Category(id: 'c', name: 'Supplies')],
  );

  @override
  Future<List<Expense>> readLedger({
    ExpenseCursor? after,
    LedgerPeriod? period,
    String? categoryId,
    Currency? currency,
  }) async {
    cursors.add(after?.id);
    if (cursors.length == 3) throw LedgerIssue.storageUnavailable;
    return rows.skip(int.tryParse(after?.id ?? '') ?? 0).take(50).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
