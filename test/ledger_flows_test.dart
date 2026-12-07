import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:expenseflow/data/device_documents.dart';
import 'package:expenseflow/data/ledger_archive_rows.dart';
import 'package:expenseflow/data/ledger_backup.dart';
import 'package:expenseflow/domain/ledger.dart';
import 'package:expenseflow/domain/ledger_values.dart';
import 'package:expenseflow/domain/receipt.dart';
import 'package:expenseflow/main.dart';
import 'package:expenseflow/ui/copy.dart';
import 'package:expenseflow/ui/ledger_controller.dart';
import 'package:expenseflow/ui/ledger_page.dart';
import 'package:expenseflow/ui/monthly_review.dart';
import 'package:expenseflow/ui/recovery_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);

LedgerCopy _copy() => LedgerCopy.decode(
  File('public/expenseflow.model.json').readAsStringSync(),
);

final class _FakeDocuments extends DeviceDocuments {
  _FakeDocuments({
    this.saveResult = true,
    this.interrupted = false,
  });

  bool saveResult;
  Uint8List? pickBytes;
  bool interrupted;
  String? lastSavedCsv;

  @override
  Future<bool> consumeInterruption() async => interrupted;

  @override
  Future<bool> pickInto(
    File file, {
    int? maxBytes,
    bool image = false,
  }) async {
    if (pickBytes == null) return false;
    await file.writeAsBytes(pickBytes!);
    return true;
  }

  @override
  Future<bool> save(File file, {required String mime}) async {
    if (mime == 'text/csv') lastSavedCsv = await file.readAsString();
    return saveResult;
  }
}

final class _FakeLedger implements LedgerRepository {
  Book? book = const Book(
    id: 'book-1',
    name: 'Corner Shop',
    currency: Currency.usd,
  );
  final categories = <Category>[
    const Category(id: 'cat-1', name: 'Supplies', usage: 2),
  ];
  final expenses = <Expense>[];
  final receipts = <String, ReceiptImage>{};
  bool failNextRead = false;

  @override
  Future<LedgerSetup?> readSetup() async {
    final current = book;
    if (current == null) return null;
    return LedgerSetup(
      current,
      categories.where((c) => !c.archived).toList(growable: false),
    );
  }

  @override
  Future<LedgerSetup> createBook(BookSetup setup) async {
    book = Book(id: 'book-1', name: setup.name, currency: setup.currency);
    categories
      ..clear()
      ..add(Category(id: 'cat-1', name: setup.categoryName));
    return (await readSetup())!;
  }

  @override
  Future<List<Expense>> readLedger({
    ExpenseCursor? after,
    LedgerFilter filter = const LedgerFilter(),
  }) async {
    if (failNextRead) {
      failNextRead = false;
      throw LedgerIssue.storageUnavailable;
    }
    return expenses.where(filter.includes).take(ledgerPageSize).toList();
  }

  @override
  Future<Expense> saveExpense(String id, ExpenseDraft draft) async {
    final category = categories.firstWhere((c) => c.id == draft.categoryId);
    final created = Expense(
      id: id,
      draft: draft,
      categoryName: category.name,
      revision: 1,
      createdAt: DateTime.utc(2026, 11, 10),
    );
    expenses.insert(0, created);
    return created;
  }

  @override
  Future<Expense> editExpense(Expense previous, ExpenseDraft draft) async {
    final category = categories.firstWhere((c) => c.id == draft.categoryId);
    final updated = Expense(
      id: previous.id,
      draft: draft,
      categoryName: category.name,
      revision: previous.revision + 1,
      createdAt: previous.createdAt,
      receiptId: previous.receiptId,
    );
    final idx = expenses.indexWhere((e) => e.id == previous.id);
    expenses[idx] = updated;
    return updated;
  }

  @override
  Future<void> deleteExpense(Expense previous) async {
    expenses.removeWhere((e) => e.id == previous.id);
    if (previous.receiptId != null) receipts.remove(previous.receiptId);
  }

  @override
  Future<List<CategoryTotal>> review(
    LedgerPeriod period, {
    String merchant = '',
  }) async {
    final scope = LedgerFilter(period: period, merchant: merchant);
    final grouped = <(String, Currency), int>{};
    final counts = <(String, Currency), int>{};
    for (final e in expenses.where(scope.includes)) {
      final key = (e.draft.categoryId, e.draft.amount.currency);
      grouped[key] = (grouped[key] ?? 0) + e.draft.amount.minorUnits;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return [
      for (final entry in grouped.entries)
        (
          category: categories.firstWhere((c) => c.id == entry.key.$1),
          currency: entry.key.$2,
          minorUnits: entry.value,
          count: counts[entry.key]!,
        ),
    ];
  }

  @override
  Future<void> visitPeriod(
    LedgerFilter filter,
    Future<void> Function(List<Expense>) visit,
  ) async {
    await visit(expenses.where(filter.includes).toList(growable: false));
  }

  @override
  Future<List<Category>> readCategories() async => List.of(categories);

  @override
  Future<void> saveCategory(
    String name, {
    Category? previous,
    bool archived = false,
  }) async {
    final trimmed = requiredText(name, maxCategoryNameLength);
    final norm = normalizedCategoryName(trimmed);
    if (categories.any(
      (c) => c.id != previous?.id && normalizedCategoryName(c.name) == norm,
    )) {
      throw LedgerIssue.categoryDuplicate;
    }
    if (previous == null) {
      categories.add(
        Category(
          id: 'cat-${categories.length + 1}',
          name: trimmed,
          archived: archived,
        ),
      );
    } else {
      final idx = categories.indexWhere((c) => c.id == previous.id);
      categories[idx] = Category(
        id: previous.id,
        name: trimmed,
        archived: archived,
        usage: previous.usage,
      );
    }
  }

  @override
  Future<ReceiptImage?> readReceipt(String receiptId) async =>
      receipts[receiptId];

  @override
  Future<Expense> changeReceipt(Expense previous, ReceiptImage? receipt) async {
    String? receiptId;
    if (receipt != null) {
      receiptId = 'rec-${receipts.length + 1}';
      receipts[receiptId] = receipt;
    }
    final updated = Expense(
      id: previous.id,
      draft: previous.draft,
      categoryName: previous.categoryName,
      revision: previous.revision + 1,
      createdAt: previous.createdAt,
      receiptId: receiptId,
    );
    final idx = expenses.indexWhere((e) => e.id == previous.id);
    if (idx >= 0) expenses[idx] = updated;
    return updated;
  }

  @override
  Future<List<Expense>> readSelection(Map<String, int> selected) async =>
      expenses
          .where((e) => selected[e.id] == e.revision)
          .toList(growable: false);
}

final class _FakeStagedBackup implements StagedBackup {
  _FakeStagedBackup(this.preview, {this.onCommit});

  @override
  final BackupPreview preview;
  final Future<void> Function()? onCommit;
  bool closed = false;

  @override
  Future<void> commit({ArchiveProgress? progress}) async {
    progress?.call(0, 4);
    if (onCommit != null) await onCommit!();
    progress?.call(4, 4);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _FakeBackupGateway implements BackupGateway {
  _FakeBackupGateway(this.ledgerPath, {this.staged});

  @override
  final String ledgerPath;
  StagedBackup? staged;
  bool writeCanceled = false;

  @override
  Future<void> writeTo(File file, {ArchiveProgress? progress}) async {
    progress?.call(0, 2);
    await file.writeAsBytes([1, 2, 3]);
    progress?.call(2, 2);
  }

  @override
  Future<StagedBackup> stage(File file, {ArchiveProgress? progress}) async {
    progress?.call(0, 2);
    progress?.call(2, 2);
    return staged!;
  }
}

Future<void> _settleIo(
  WidgetTester tester,
  Finder target, {
  bool waitIdle = true,
}) async {
  for (
    var i = 0;
    i < 80 &&
        (target.evaluate().isEmpty ||
            (waitIdle &&
                find.byType(LinearProgressIndicator).evaluate().isNotEmpty));
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(target, findsWidgets);
  if (waitIdle) expect(find.byType(LinearProgressIndicator), findsNothing);
}

Future<void> _drainIo(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets(
    'MonthlyReviewPage validates YYYY-MM, splits currencies and avoids truncation at 2x text scale',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);

      final repo = _FakeLedger()
        ..expenses.addAll([
          Expense(
            id: 'e-usd',
            draft: ExpenseDraft(
              date: BusinessDate.parse('2026-11-10'),
              amount: Money.parse(Currency.usd, '10.34'),
              categoryId: 'cat-1',
              merchant: 'Paper Co',
            ),
            categoryName: 'Supplies',
            revision: 2,
            createdAt: DateTime.utc(2026, 11, 10),
          ),
          Expense(
            id: 'e-jpy',
            draft: ExpenseDraft(
              date: BusinessDate.parse('2026-11-12'),
              amount: Money.parse(Currency.jpy, '900'),
              categoryId: 'cat-1',
              merchant: 'Rail Co',
            ),
            categoryName: 'Supplies',
            revision: 1,
            createdAt: DateTime.utc(2026, 11, 12),
          ),
        ]);
      final controller = LedgerController(repo);
      addTearDown(controller.dispose);
      await controller.start();

      LedgerFilter? popped;
      await tester.pumpWidget(
        CopyScope(
          copy: _copy(),
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    popped = await Navigator.push<LedgerFilter>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MonthlyReviewPage(controller),
                      ),
                    );
                  },
                  child: const Text('Review'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      // Label is crisp and non-ellipsized even at 2.0x text scaling.
      expect(find.text('Merchant filter'), findsOneWidget);
      expect(find.text('Optional substring match'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), '2026-13');
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid month as YYYY-MM.'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), '2026-11');
      await tester.tap(find.text('Apply filters'));
      await tester.pumpAndSettle();
      expect(find.text('USD 10.34'), findsWidgets);
      expect(find.text('JPY 900'), findsWidgets);

      await tester.scrollUntilVisible(
        find.text('View all JPY expenses'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('View all JPY expenses'));
      await tester.pumpAndSettle();
      expect(popped?.currency, Currency.jpy);
      expect(popped?.period?.month, '2026-11');
    },
  );

  testWidgets(
    'RecoveryPage distinguishes saved backup from canceled picker and blocks occupied restore',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('ef-rec-ui-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final ledgerPath = '${tempDir.path}/ledger.sqlite';
      final docs = _FakeDocuments(saveResult: false);
      final staged = _FakeStagedBackup(
        const BackupPreview(
          bookName: 'Corner Shop',
          currency: Currency.usd,
          categoryCount: 1,
          expenseCount: 2,
          receiptCount: 1,
          totals: {Currency.usd: 1034, Currency.jpy: 900},
        ),
      );
      final backup = _FakeBackupGateway(ledgerPath, staged: staged);

      // 1) Occupied book: save canceled vs saved, and preview blocks Restore book.
      await tester.pumpWidget(
        CopyScope(
          copy: _copy(),
          child: MaterialApp(
            home: RecoveryPage(backup: backup, hasBook: true, documents: docs),
          ),
        ),
      );

      await tester.tap(find.text('Create recovery backup'));
      await tester.pumpAndSettle();
      expect(find.text('Save a private backup?'), findsOneWidget);
      await tester.tap(find.text('Choose destination'));
      await _settleIo(tester, find.text('Transfer canceled.'));
      expect(find.text('Transfer canceled.'), findsOneWidget);
      expect(find.text('Backup saved'), findsNothing);

      docs.saveResult = true;
      await tester.tap(find.text('Create recovery backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose destination'));
      await _settleIo(tester, find.text('Backup saved'));
      expect(find.text('Backup saved'), findsOneWidget);

      docs.pickBytes = Uint8List.fromList([1, 2, 3]);
      await tester.tap(find.text('Choose backup to restore'));
      await _settleIo(tester, find.text('Restore preview'));
      expect(find.text('Restore preview'), findsOneWidget);
      expect(find.text('Book currency · USD'), findsOneWidget);
      expect(find.text('2 expenses · 1 categories · 1 receipts'), findsOneWidget);
      expect(find.text('USD 10.34'), findsOneWidget);
      expect(find.text('JPY 900'), findsOneWidget);
      expect(
        find.text(
          'This device already has a book. Restore this file in a fresh installation to keep both books intact.',
        ),
        findsOneWidget,
      );
      expect(find.text('Restore book'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await _settleIo(tester, find.text('Transfer canceled.'));
      expect(staged.closed, isTrue);

      // 2) Fresh book: restore confirms and pops true.
      var committed = false;
      final freshStaged = _FakeStagedBackup(
        staged.preview,
        onCommit: () async => committed = true,
      );
      backup.staged = freshStaged;
      bool? popped;
      await tester.pumpWidget(
        CopyScope(
          copy: _copy(),
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    popped = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => RecoveryPage(
                          backup: backup,
                          hasBook: false,
                          documents: docs,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open recovery'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open recovery'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose backup to restore'));
      await _settleIo(tester, find.text('Restore preview'));
      await tester.tap(find.text('Restore book'));
      await _settleIo(tester, find.text('Open recovery'));
      await _drainIo(tester);
      expect(committed, isTrue);
      expect(freshStaged.closed, isTrue);
      expect(popped, isTrue);
    },
  );

  testWidgets(
    'LedgerPage distinguishes CSV saved vs canceled picker, ExpenseDetail handles missing receipt, CategoriesPage archives and reactivates',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('ef-flows-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final ledgerPath = '${tempDir.path}/ledger.sqlite';
      final docs = _FakeDocuments(saveResult: false);
      final repo = _FakeLedger()
        ..expenses.addAll([
          Expense(
            id: 'e-1',
            draft: ExpenseDraft(
              date: BusinessDate.parse('2026-11-10'),
              amount: Money.parse(Currency.usd, '10.34'),
              categoryId: 'cat-1',
              merchant: 'Paper Co',
            ),
            categoryName: 'Supplies',
            revision: 2,
            createdAt: DateTime.utc(2026, 11, 10),
            receiptId: 'missing-rec',
          ),
        ]);
      final controller = LedgerController(repo);
      addTearDown(controller.dispose);
      await controller.start();

      await tester.pumpWidget(
        CopyScope(
          copy: _copy(),
          child: MaterialApp(
            home: ListenableBuilder(
              listenable: controller,
              builder: (_, _) => LedgerPage(
                controller,
                ledgerPath: ledgerPath,
                onRecovery: () {},
                documents: docs,
              ),
            ),
          ),
        ),
      );

      // Select expense and distinguish canceled vs saved CSV picker
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export selected (1)'));
      await _settleIo(tester, find.text('Choose destination'), waitIdle: false);
      await tester.tap(find.text('Choose destination'));
      await _settleIo(tester, find.text('Transfer canceled.'));
      expect(find.text('Transfer canceled.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));

      docs.saveResult = true;
      await tester.tap(find.text('Export selected (1)'));
      await _settleIo(tester, find.text('Choose destination'), waitIdle: false);
      await tester.tap(find.text('Choose destination'));
      await _settleIo(tester, find.text('CSV saved'));
      expect(find.text('CSV saved'), findsOneWidget);
      expect(docs.lastSavedCsv, contains('"e-1","2026-11-10","Paper Co"'));

      // Missing receipt shows relink/remove controls; canceling picker preserves expense
      await tester.tap(find.text('Paper Co'));
      await tester.pumpAndSettle();
      expect(
        find.text('This receipt is unavailable. You can replace or remove it.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Replace receipt image'));
      await _drainIo(tester);
      expect(find.text('Paper Co'), findsOneWidget);

      // Attach valid PNG replaces missing receipt (runAsync handles dart:ui codec)
      docs.pickBytes = _png;
      await tester.tap(find.text('Replace receipt image'));
      await _settleIo(tester, find.byType(Image));
      expect(find.byType(Image), findsOneWidget);
      expect(
        repo.receipts.values.single.sha256Hex,
        sha256.convert(_png).toString(),
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      // Categories: duplicate rejected, archive + reactivate
      await tester.tap(find.byTooltip('Categories'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  supplies ');
      await tester.tap(find.widgetWithText(FilledButton, 'Save on this device'));
      await tester.pumpAndSettle();
      expect(
        find.text('A category with this name already exists.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Archive category'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive category'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reactivate category'), findsOneWidget);
      await tester.tap(find.byTooltip('Reactivate category'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Archive category'), findsOneWidget);
    },
  );

  testWidgets(
    'ExpenseFlow app shell handles startup retry, interruption notice, background conceal and setup',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('ef-app-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final repo = _FakeLedger()..book = null;
      final backup = _FakeBackupGateway('${tempDir.path}/ledger.sqlite');
      final docs = _FakeDocuments(interrupted: true);
      var failOpen = true;

      await tester.pumpWidget(
        CopyScope(
          copy: _copy(),
          child: ExpenseFlow(
            documents: docs,
            openStore: () async {
              if (failOpen) {
                failOpen = false;
                throw LedgerIssue.storageUnavailable;
              }
              return (
                repository: repo,
                backup: backup,
                close: () async {},
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Your ledger couldn’t be opened. Your data stays on this device.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('File transfer interrupted'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Create your expense book'), findsOneWidget);

      // Background lifecycle conceals surface
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.text('Ledger hidden'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Ledger hidden'), findsNothing);

      // Complete setup transitions to LedgerPage
      await tester.enterText(find.byType(TextFormField).at(0), 'Main Shop');
      await tester.enterText(find.byType(TextFormField).at(1), 'Stock');
      await tester.tap(find.text('Create book'));
      await tester.pumpAndSettle();
      expect(find.text('Main Shop'), findsOneWidget);
      expect(find.text('Your book is empty'), findsOneWidget);
    },
  );
}
