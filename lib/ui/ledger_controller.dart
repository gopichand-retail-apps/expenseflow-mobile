import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import '../domain/receipt.dart';

final class LedgerController extends ChangeNotifier {
  LedgerController(this._repository);
  final LedgerRepository _repository;

  LedgerSetup? setup;
  List<Expense> rows = const [];
  bool loading = false;
  bool hasMore = false;
  bool listFailed = false;
  bool _disposed = false;
  Future<void> Function()? _retry;
  LedgerPeriod? period;
  Category? category;
  Currency? currency;
  final _selected = <String, int>{};
  int get selectedCount => _selected.length;
  bool isSelected(Expense expense) => _selected.containsKey(expense.id);

  Future<void> start() async {
    setup = await _repository.readSetup();
    if (setup != null) await refresh();
  }

  Future<void> createBook(BookSetup draft) async {
    setup = await _repository.createBook(draft);
    if (!_disposed) notifyListeners();
  }

  Future<Expense> saveExpense(String id, ExpenseDraft draft) =>
      _repository.saveExpense(id, draft);

  Future<Expense> editExpense(Expense previous, ExpenseDraft draft) async {
    final saved = await _repository.editExpense(previous, draft);
    await _afterEdit(saved);
    return saved;
  }

  Future<Expense> changeReceipt(Expense previous, ReceiptImage? receipt) async {
    final saved = await _repository.changeReceipt(previous, receipt);
    await _afterEdit(saved);
    return saved;
  }

  Future<void> _afterEdit(Expense saved) async {
    if (_selected.containsKey(saved.id)) _selected[saved.id] = saved.revision;
    await _reloadLoaded();
  }

  Future<void> deleteExpense(Expense previous) async {
    await _repository.deleteExpense(previous);
    _selected.remove(previous.id);
    await _reloadLoaded();
  }

  Future<ReceiptImage?> readReceipt(String id) => _repository.readReceipt(id);

  Future<List<Category>> readCategories() => _repository.readCategories();

  Future<void> saveCategory(
    String name, {
    Category? previous,
    bool archived = false,
  }) async {
    await _repository.saveCategory(
      name,
      previous: previous,
      archived: archived,
    );
    setup = await _repository.readSetup();
    await _reloadLoaded();
  }

  Future<List<CategoryTotal>> review(LedgerPeriod month) =>
      _repository.review(month);

  Future<void> filter(
    LedgerPeriod? month,
    Category? selectedCategory,
    Currency? selectedCurrency,
  ) async {
    if (loading) return;
    period = month;
    category = selectedCategory;
    currency = selectedCurrency;
    rows = const [];
    await refresh();
  }

  void toggleSelection(Expense expense) {
    if (isSelected(expense)) {
      _selected.remove(expense.id);
    } else {
      _selected[expense.id] = expense.revision;
    }
    notifyListeners();
  }

  void clearSelection() {
    _selected.clear();
    notifyListeners();
  }

  Future<List<Expense>> readSelection() =>
      _repository.readSelection(Map.of(_selected));

  Future<void> refresh() => _load(null, replace: true);

  Future<void> nextPage() => _load(_cursor(rows), replace: false);

  Future<void> retry() async => _retry?.call();

  Future<void> _reloadLoaded() async {
    while (loading && !_disposed) {
      await _pendingLoad;
    }
    await _load(null, replace: true, minimum: rows.length);
  }

  Future<void>? _pendingLoad;

  Future<void> _load(
    ExpenseCursor? after, {
    required bool replace,
    int minimum = 0,
  }) async {
    if (loading || _disposed) return;
    final task = _read(after, replace: replace, minimum: minimum);
    _pendingLoad = task;
    try {
      await task;
    } finally {
      if (identical(_pendingLoad, task)) _pendingLoad = null;
    }
  }

  Future<void> _read(
    ExpenseCursor? after, {
    required bool replace,
    required int minimum,
  }) async {
    loading = true;
    listFailed = false;
    _retry = null;
    notifyListeners();
    try {
      final loaded = <Expense>[];
      var cursor = after;
      do {
        final result = await _repository.readLedger(
          after: cursor,
          period: period,
          categoryId: category?.id,
          currency: currency,
        );
        loaded.addAll(result);
        hasMore = result.length == ledgerPageSize;
        cursor = _cursor(result);
      } while (hasMore && loaded.length < minimum);
      rows = List.unmodifiable([if (!replace) ...rows, ...loaded]);
    } catch (_) {
      listFailed = true;
      _retry = () => _load(after, replace: replace, minimum: minimum);
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  ExpenseCursor? _cursor(List<Expense> expenses) => expenses.isEmpty
      ? null
      : (date: expenses.last.draft.date, id: expenses.last.id);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
