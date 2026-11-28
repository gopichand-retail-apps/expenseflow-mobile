import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/device_documents.dart';
import '../data/ledger_csv.dart';
import '../data/private_path.dart';
import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'categories_page.dart';
import 'common.dart';
import 'copy.dart';
import 'expense_detail.dart';
import 'expense_form.dart';
import 'ledger_controller.dart';
import 'monthly_review.dart';

class LedgerPage extends StatefulWidget {
  const LedgerPage(
    this.controller, {
    required this.ledgerPath,
    required this.onRecovery,
    super.key,
  });
  final LedgerController controller;
  final String ledgerPath;
  final VoidCallback onRecovery;

  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  LedgerController get controller => widget.controller;
  bool _exporting = false;
  LedgerIssue? _exportIssue;

  Future<void> _showExpense(
    BuildContext context,
    Expense expense, {
    bool saved = false,
  }) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ExpenseDetail(
          expense,
          controller,
          saved: saved,
          ledgerPath: widget.ledgerPath,
        ),
      ),
    );
    if (deleted == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.text(Copy.expenseDeleted))),
      );
    }
  }

  Future<void> _record(BuildContext context, LedgerSetup setup) async {
    final expense = await Navigator.of(context).push<Expense>(
      MaterialPageRoute(
        builder: (_) =>
            ExpenseFormPage(setup: setup, save: controller.saveExpense),
      ),
    );
    if (expense == null || !context.mounted) return;
    await controller.refresh();
    if (context.mounted) _showExpense(context, expense, saved: true);
  }

  Future<void> _review() async {
    final filter = await Navigator.push<MonthFilter>(
      context,
      MaterialPageRoute(builder: (_) => MonthlyReviewPage(controller)),
    );
    if (filter == null || !mounted) return;
    await controller.filter(filter.period, filter.category, filter.currency);
  }

  Future<void> _export() async {
    if (_exporting || controller.selectedCount == 0) return;
    setState(() {
      _exporting = true;
      _exportIssue = null;
    });
    try {
      final selected = await controller.readSelection();
      if (!mounted || !await _confirmExport(selected) || !mounted) return;
      final directory = await privateTransferDirectory(widget.ledgerPath);
      try {
        final file = File('${directory.path}/expenseflow-selection.csv');
        await file.writeAsString(selectedExpensesCsv(selected), flush: true);
        if (await const DeviceDocuments().save(file, mime: 'text/csv') &&
            mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(context.text(Copy.csvSaved))));
        }
      } finally {
        await directory.delete(recursive: true);
      }
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _exportIssue = issue);
    } on FileSystemException {
      if (mounted) setState(() => _exportIssue = LedgerIssue.fileUnavailable);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<bool> _confirmExport(List<Expense> selected) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.text(Copy.csvTitle)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.text(Copy.csvConsent, {
                    'count': '${selected.length}',
                  }),
                ),
                const SizedBox(height: 8),
                Text(
                  '${selected.last.draft.date.iso} – ${selected.first.draft.date.iso}',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.text(Copy.cancel)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.text(Copy.chooseDestination)),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final setup = controller.setup!;
    final theme = Theme.of(context);
    return PopScope<void>(
      canPop: !_exporting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.text(Copy.appName)),
          actions: [
            IconButton(
              onPressed: controller.loading || _exporting ? null : _review,
              tooltip: context.text(Copy.monthlyReview),
              icon: const Icon(Icons.calendar_month_outlined),
            ),
            IconButton(
              onPressed: _exporting
                  ? null
                  : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CategoriesPage(controller),
                      ),
                    ),
              tooltip: context.text(Copy.categories),
              icon: const Icon(Icons.category_outlined),
            ),
            IconButton(
              onPressed: _exporting ? null : widget.onRecovery,
              tooltip: context.text(Copy.recovery),
              icon: const Icon(Icons.backup_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: ReadingWidth(
            child: Column(
              children: [
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    itemCount: controller.rows.length + 2,
                    itemBuilder: (context, index) {
                      if (index == 0) return _header(context, setup.book);
                      if (index > controller.rows.length) {
                        return _footer(context);
                      }
                      final expense = controller.rows[index - 1];
                      return Card(
                        key: ValueKey(expense.id),
                        elevation: 0,
                        margin: const EdgeInsets.only(bottom: 8),
                        color: theme.colorScheme.surfaceContainerLow,
                        child: ListTile(
                          leading: Tooltip(
                            message: context.text(Copy.selectExpense),
                            child: Checkbox(
                              value: controller.isSelected(expense),
                              onChanged: _exporting
                                  ? null
                                  : (_) => controller.toggleSelection(expense),
                            ),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          title: Text(expense.draft.merchant),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.text(Copy.rowMetadata, {
                                  'date': expense.draft.date.iso,
                                  'category': expense.categoryName,
                                }),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                amountText(context, expense.draft.amount),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _exporting
                              ? null
                              : () => _showExpense(context, expense),
                          titleTextStyle: theme.textTheme.titleMedium,
                        ),
                      );
                    },
                  ),
                ),
                if (_exportIssue case final issue?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: IssueNotice(issueText(context, issue)),
                  ),
                if (_exporting)
                  LinearProgressIndicator(
                    semanticsLabel: context.text(Copy.transferring),
                  ),
                if (controller.selectedCount > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _exporting ? null : _export,
                            child: Text(
                              context.text(Copy.exportSelection, {
                                'count': '${controller.selectedCount}',
                              }),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _exporting
                              ? null
                              : controller.clearSelection,
                          tooltip: context.text(Copy.clearSelection),
                          icon: const Icon(Icons.clear),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          controller.loading ||
                              _exporting ||
                              setup.categories.isEmpty
                          ? null
                          : () => _record(context, setup),
                      icon: const Icon(Icons.add),
                      label: Text(context.text(Copy.addExpense)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Book book) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.lock_outline,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              Text(
                context.text(Copy.privateDevice),
                style: theme.textTheme.labelLarge,
              ),
              Text(book.currency.code, style: theme.textTheme.labelLarge),
            ],
          ),
          const SizedBox(height: 12),
          Text(book.name, style: theme.textTheme.headlineMedium),
          const SizedBox(height: 16),
          Divider(color: theme.colorScheme.outlineVariant),
          const SizedBox(height: 8),
          Text(
            context.text(Copy.ledgerTitle),
            style: theme.textTheme.titleLarge,
          ),
          if (controller.period case final period?) ...[
            Text(
              [
                context.text(Copy.reviewMonthFilter, {'month': period.month}),
                if (controller.category case final category?) category.name,
                if (controller.currency case final currency?) currency.code,
              ].join(' · '),
            ),
            TextButton(
              onPressed: controller.loading || _exporting
                  ? null
                  : () => controller.filter(null, null, null),
              child: Text(context.text(Copy.clearFilter)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    if (controller.loading) {
      return Center(
        child: CircularProgressIndicator(
          semanticsLabel: context.text(Copy.loading),
        ),
      );
    }
    if (controller.listFailed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IssueNotice(context.text(Copy.listError)),
          TextButton(
            onPressed: controller.retry,
            child: Text(context.text(Copy.retry)),
          ),
        ],
      );
    }
    if (controller.rows.isEmpty) {
      if (controller.period != null) {
        return Text(context.text(Copy.filteredEmpty));
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.text(Copy.emptyTitle),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(context.text(Copy.emptyBody)),
          ],
        ),
      );
    }
    if (controller.hasMore) {
      return OutlinedButton(
        onPressed: controller.nextPage,
        child: Text(context.text(Copy.loadMore)),
      );
    }
    return const SizedBox.shrink();
  }
}
