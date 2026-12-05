import 'dart:convert';

import 'package:flutter/widgets.dart';

enum Copy {
  appName,
  loading,
  startupError,
  retry,
  privateDevice,
  setupTitle,
  setupIntro,
  setupPrivacy,
  bookName,
  categoryName,
  defaultCurrency,
  createBook,
  creatingBook,
  ledgerTitle,
  emptyTitle,
  emptyBody,
  addExpense,
  loadMore,
  listError,
  entryTitle,
  amount,
  amountFractionHelp,
  amountWholeHelp,
  date,
  dateHint,
  category,
  merchant,
  note,
  save,
  saving,
  saved,
  detailTitle,
  expenseAmount,
  rowMetadata,
  required,
  textTooLong,
  invalidAmount,
  invalidDate,
  invalidMonth,
  noteTooLong,
  bookExists,
  noBook,
  categoryUnavailable,
  saveConflict,
  storageUnavailable,
  discardTitle,
  discardText,
  keepEditing,
  discard,
  hidden,
  back,
  deviceLabel,
  recovery,
  createBackup,
  backupConsentTitle,
  backupConsent,
  chooseDestination,
  backupSaved,
  chooseBackup,
  restorePreview,
  backupCounts,
  restoreConfirm,
  restoreBlocked,
  restoreComplete,
  preparingBackup,
  savingBackup,
  copyingBackup,
  checkingBackup,
  restoringBackup,
  recoveryStorageUnavailable,
  transferCanceled,
  transferInterruptedTitle,
  transferInterrupted,
  dismissNotice,
  transferring,
  cancel,
  invalidBackup,
  unsupportedBackup,
  fileTooLarge,
  fileUnavailable,
  currency,
  editTitle,
  editConfirmTitle,
  editConfirmText,
  applyEdit,
  deleteTitle,
  deleteConfirmText,
  deleteExpense,
  expenseDeleted,
  staleExpense,
  receipt,
  attachReceipt,
  replaceReceipt,
  removeReceipt,
  removeReceiptText,
  invalidReceipt,
  missingReceipt,
  categories,
  addCategory,
  renameCategory,
  categoryLabel,
  categoryUsage,
  categoryDuplicate,
  categoryChanged,
  archiveCategory,
  reactivateCategory,
  archiveCategoryText,
  noActiveCategory,
  recoverCategories,
  continueRecording,
  monthlyReview,
  month,
  monthFormat,
  viewMonth,
  merchantFilter,
  merchantFilterHelp,
  applyReviewFilters,
  reviewMerchantFilter,
  viewCurrencyExpenses,
  noMonthExpenses,
  categoryReviewCount,
  reviewMonthFilter,
  clearFilter,
  filteredEmpty,
  selectExpense,
  exportSelection,
  exportPeriod,
  csvTitle,
  periodCsvTitle,
  csvConsent,
  csvOutsideScope,
  csvOutsideCurrency,
  csvSaved,
  clearSelection,
}

final class LedgerCopy {
  LedgerCopy._(this._messages);
  final Map<String, String> _messages;

  static LedgerCopy decode(String source) {
    final data = jsonDecode(source);
    if (data is! Map<String, dynamic> ||
        data['version'] != 1 ||
        data['defaultLocale'] != 'en-US') {
      throw const FormatException('Invalid ExpenseFlow content header');
    }
    final locales = data['locales'];
    if (locales is! Map<String, dynamic> || locales.length != 1) {
      throw const FormatException('Expected one bundled catalog');
    }
    final messages = locales['en-US'];
    if (messages is! Map<String, dynamic> ||
        messages.length != Copy.values.length) {
      throw const FormatException('Invalid ExpenseFlow catalog');
    }
    final values = <String, String>{};
    for (final key in Copy.values) {
      final value = messages[key.name];
      if (value is! String || value.trim().isEmpty) {
        throw const FormatException('Missing ExpenseFlow message');
      }
      final fields = _placeholder
          .allMatches(value)
          .map((match) => match[1]!)
          .toSet();
      final expected = _fieldsFor(key);
      if (!expected.containsAll(fields) || fields.length != expected.length) {
        throw const FormatException('Invalid ExpenseFlow message parameters');
      }
      values[key.name] = value;
    }
    return LedgerCopy._(Map.unmodifiable(values));
  }

  static final _placeholder = RegExp(r'\{([a-z]+)\}');

  static Set<String> _fieldsFor(Copy key) => switch (key) {
    Copy.amount || Copy.viewCurrencyExpenses => {'currency'},
    Copy.expenseAmount => {'currency', 'amount'},
    Copy.rowMetadata => {'date', 'category'},
    Copy.backupCounts => {'expenses', 'categories', 'receipts'},
    Copy.categoryUsage ||
    Copy.categoryReviewCount ||
    Copy.exportSelection ||
    Copy.csvOutsideScope ||
    Copy.csvConsent => {'count'},
    Copy.csvOutsideCurrency => {'currency', 'count'},
    Copy.reviewMonthFilter => {'month'},
    Copy.reviewMerchantFilter => {'merchant'},
    _ => const {},
  };

  String text(Copy key, [Map<String, String> fields = const {}]) =>
      _messages[key.name]!.replaceAllMapped(
        _placeholder,
        (match) => fields[match[1]!]!,
      );
}

class CopyScope extends InheritedWidget {
  const CopyScope({required this.copy, required super.child, super.key});
  final LedgerCopy copy;

  static LedgerCopy of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CopyScope>()!.copy;

  @override
  bool updateShouldNotify(CopyScope oldWidget) => oldWidget.copy != copy;
}

extension LocalCopy on BuildContext {
  String text(Copy key, [Map<String, String> fields = const {}]) =>
      CopyScope.of(this).text(key, fields);
}
