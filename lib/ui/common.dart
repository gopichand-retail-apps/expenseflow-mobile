import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../domain/ledger_values.dart';
import 'copy.dart';

ThemeData ledgerTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff145747),
        brightness: brightness,
      ).copyWith(
        surface: dark ? const Color(0xff16231e) : const Color(0xfffaf8f2),
        onSurface: dark ? const Color(0xffe9f2ea) : const Color(0xff182822),
        primary: dark ? const Color(0xff91d6b8) : const Color(0xff145747),
        onPrimary: dark ? const Color(0xff10291f) : Colors.white,
      );
  return ThemeData(
    colorScheme: colors,
    inputDecorationTheme: const InputDecorationThemeData(
      border: OutlineInputBorder(),
      filled: true,
      errorMaxLines: 3,
      helperMaxLines: 3,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      ),
    ),
  );
}

class ReadingWidth extends StatelessWidget {
  const ReadingWidth({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: child,
    ),
  );
}

String amountText(BuildContext context, Money amount) => context.text(
  Copy.expenseAmount,
  {'currency': amount.currency.code, 'amount': amount.decimal},
);

String issueText(BuildContext context, LedgerIssue issue) =>
    context.text(switch (issue) {
      LedgerIssue.textRequired => Copy.required,
      LedgerIssue.textTooLong => Copy.textTooLong,
      LedgerIssue.invalidDate => Copy.invalidDate,
      LedgerIssue.invalidMonth => Copy.invalidMonth,
      LedgerIssue.invalidAmount => Copy.invalidAmount,
      LedgerIssue.noteTooLong => Copy.noteTooLong,
      LedgerIssue.bookExists => Copy.bookExists,
      LedgerIssue.noBook => Copy.noBook,
      LedgerIssue.categoryUnavailable => Copy.categoryUnavailable,
      LedgerIssue.saveConflict => Copy.saveConflict,
      LedgerIssue.storageUnavailable => Copy.storageUnavailable,
      LedgerIssue.invalidBackup => Copy.invalidBackup,
      LedgerIssue.unsupportedBackup => Copy.unsupportedBackup,
      LedgerIssue.fileTooLarge => Copy.fileTooLarge,
      LedgerIssue.fileUnavailable => Copy.fileUnavailable,
      LedgerIssue.staleExpense => Copy.staleExpense,
      LedgerIssue.categoryDuplicate => Copy.categoryDuplicate,
      LedgerIssue.categoryChanged => Copy.categoryChanged,
      LedgerIssue.invalidReceipt => Copy.invalidReceipt,
      LedgerIssue.missingReceipt => Copy.missingReceipt,
    });

Future<bool> confirmAction(
  BuildContext context, {
  required Copy title,
  required Copy message,
  required Copy action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.text(title)),
        content: Text(context.text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.text(Copy.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.text(action)),
          ),
        ],
      ),
    ) ==
    true;

String? validateField(BuildContext context, void Function() check) {
  try {
    check();
    return null;
  } on LedgerIssue catch (issue) {
    return issueText(context, issue);
  }
}

LedgerIssue fileSystemIssue(FileSystemException error) =>
    error.osError?.errorCode == 28
        ? LedgerIssue.storageUnavailable
        : LedgerIssue.fileUnavailable;

class IssueNotice extends StatelessWidget {
  const IssueNotice(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: color.errorContainer,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(message, style: TextStyle(color: color.onErrorContainer)),
        ),
      ),
    );
  }
}
