import 'ledger_values.dart';
import 'receipt.dart';

const ledgerPageSize = 50;

final class BookSetup {
  BookSetup({
    required String name,
    required this.currency,
    required String categoryName,
  }) : name = requiredText(name, maxBookNameLength),
       categoryName = requiredText(categoryName, maxCategoryNameLength);

  final String name;
  final Currency currency;
  final String categoryName;
}

final class Book {
  const Book({required this.id, required this.name, required this.currency});

  final String id;
  final String name;
  final Currency currency;
}

final class Category {
  const Category({
    required this.id,
    required this.name,
    this.archived = false,
    this.usage = 0,
  });

  final String id;
  final String name;
  final bool archived;
  final int usage;
}

final class LedgerSetup {
  LedgerSetup(this.book, Iterable<Category> categories)
    : categories = List.unmodifiable(categories);

  final Book book;
  final List<Category> categories;
}

final class ExpenseDraft {
  ExpenseDraft({
    required this.date,
    required this.amount,
    required this.categoryId,
    required String merchant,
    String note = '',
  }) : merchant = requiredText(merchant, maxMerchantLength),
       note = optionalNote(note);

  final BusinessDate date;
  final Money amount;
  final String categoryId;
  final String merchant;
  final String? note;
}

final class Expense {
  const Expense({
    required this.id,
    required this.draft,
    required this.categoryName,
    required this.revision,
    required this.createdAt,
    this.receiptId,
  });

  final String id;
  final ExpenseDraft draft;
  final String categoryName;
  final int revision;
  final DateTime createdAt;
  final String? receiptId;
}

typedef ExpenseCursor = ({BusinessDate date, String id});
typedef CategoryTotal = ({
  Category category,
  Currency currency,
  int minorUnits,
  int count,
});

final class LedgerPeriod {
  LedgerPeriod(this.month) {
    if (!_monthPattern.hasMatch(month)) throw LedgerIssue.invalidMonth;
    try {
      BusinessDate.parse('$month-01');
    } on LedgerIssue {
      throw LedgerIssue.invalidMonth;
    }
  }

  static final _monthPattern = RegExp(r'^[0-9]{4}-[0-9]{2}$');

  final String month;
  String get first => '$month-01';
  String get last => '$month-31';
}

final class LedgerFilter {
  const LedgerFilter({
    this.period,
    this.category,
    this.currency,
    this.merchant = '',
  });

  final LedgerPeriod? period;
  final Category? category;
  final Currency? currency;
  final String merchant;

  bool includes(Expense expense) {
    final draft = expense.draft;
    final month = period?.month;
    return (month == null || draft.date.iso.startsWith('$month-')) &&
        (category == null || draft.categoryId == category!.id) &&
        (currency == null || draft.amount.currency == currency) &&
        _foldAscii(draft.merchant).contains(_foldAscii(merchant));
  }

  // SQLite's built-in lower() folds only ASCII. Match its literal search here.
  static final _asciiUppercase = RegExp('[A-Z]');
  static String _foldAscii(String value) => value.replaceAllMapped(
    _asciiUppercase,
    (match) => match[0]!.toLowerCase(),
  );
}

abstract interface class LedgerRepository {
  Future<LedgerSetup?> readSetup();
  Future<LedgerSetup> createBook(BookSetup setup);
  Future<List<Expense>> readLedger({
    ExpenseCursor? after,
    LedgerFilter filter = const LedgerFilter(),
  });
  Future<Expense> saveExpense(String id, ExpenseDraft draft);
  Future<Expense> editExpense(Expense previous, ExpenseDraft draft);
  Future<void> deleteExpense(Expense previous);
  Future<List<CategoryTotal>> review(
    LedgerPeriod period, {
    String merchant = '',
  });
  Future<void> visitPeriod(
    LedgerFilter filter,
    Future<void> Function(List<Expense>) visit,
  );
  Future<List<Category>> readCategories();
  Future<void> saveCategory(
    String name, {
    Category? previous,
    bool archived = false,
  });
  Future<ReceiptImage?> readReceipt(String receiptId);
  Future<Expense> changeReceipt(Expense previous, ReceiptImage? receipt);
  Future<List<Expense>> readSelection(Map<String, int> selected);
}
