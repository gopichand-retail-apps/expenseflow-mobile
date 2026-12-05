import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/device_documents.dart';
import '../data/private_path.dart';
import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'common.dart';
import 'copy.dart';
import 'expense_form.dart';
import 'ledger_controller.dart';

class ExpenseDetail extends StatefulWidget {
  const ExpenseDetail(
    this.expense,
    this.controller, {
    required this.saved,
    required this.ledgerPath,
    this.documents = const DeviceDocuments(),
    super.key,
  });

  final Expense expense;
  final LedgerController controller;
  final String ledgerPath;
  final bool saved;
  final DeviceDocuments documents;

  @override
  State<ExpenseDetail> createState() => _ExpenseDetailState();
}

class _ExpenseDetailState extends State<ExpenseDetail> {
  late var _expense = widget.expense;
  late var _saved = widget.saved;
  late Future<ReceiptImage?>? _image = _receipt();
  bool _busy = false;
  LedgerIssue? _issue;

  Future<ReceiptImage?>? _receipt() => switch (_expense.receiptId) {
    final id? => widget.controller.readReceipt(id),
    null => null,
  };

  Future<void> _edit() async {
    final corrected = await Navigator.push<Expense>(
      context,
      MaterialPageRoute(
        builder: (_) => ExpenseFormPage(
          setup: widget.controller.setup!,
          previous: _expense,
          save: (_, draft) => widget.controller.editExpense(_expense, draft),
        ),
      ),
    );
    if (corrected != null && mounted) _showSaved(corrected);
  }

  void _showSaved(Expense expense) => setState(() {
    final replaceImage = _expense.receiptId != expense.receiptId;
    _expense = expense;
    if (replaceImage) _image = _receipt();
    _saved = true;
    _issue = null;
  });

  Future<void> _mutate(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _issue = null;
    });
    try {
      await action();
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } on FileSystemException catch (error) {
      if (mounted) setState(() => _issue = fileSystemIssue(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() => _mutate(() async {
    if (!await confirmAction(
      context,
      title: Copy.deleteTitle,
      message: Copy.deleteConfirmText,
      action: Copy.deleteExpense,
    )) {
      return;
    }
    await widget.controller.deleteExpense(_expense);
    if (mounted) Navigator.pop(context, true);
  });

  Future<void> _attach() => _mutate(() async {
    final directory = await privateTransferDirectory(widget.ledgerPath);
    try {
      final file = File('${directory.path}/receipt');
      if (!await widget.documents.pickInto(
        file,
        maxBytes: maxReceiptBytes,
        image: true,
      )) {
        return;
      }
      final image = await ReceiptImage.validate(await file.readAsBytes());
      final expense = await widget.controller.changeReceipt(_expense, image);
      if (mounted) _showSaved(expense);
    } finally {
      await directory.delete(recursive: true);
    }
  });

  Future<void> _removeReceipt() => _mutate(() async {
    if (!await confirmAction(
      context,
      title: Copy.removeReceipt,
      message: Copy.removeReceiptText,
      action: Copy.removeReceipt,
    )) {
      return;
    }
    final expense = await widget.controller.changeReceipt(_expense, null);
    if (mounted) _showSaved(expense);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<bool>(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(context.text(Copy.detailTitle))),
        body: SafeArea(
          child: ReadingWidth(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_saved)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Text(
                        context.text(Copy.saved),
                        style: TextStyle(color: theme.colorScheme.primary),
                      ),
                    ),
                  ),
                Text(
                  amountText(context, _expense.draft.amount),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _expense.draft.merchant,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  context.text(Copy.rowMetadata, {
                    'date': _expense.draft.date.iso,
                    'category': _expense.categoryName,
                  }),
                ),
                if (_expense.draft.note case final note?) ...[
                  const SizedBox(height: 24),
                  Text(note),
                ],
                const SizedBox(height: 24),
                if (_issue case final issue?)
                  IssueNotice(issueText(context, issue)),
                if (_busy)
                  LinearProgressIndicator(
                    semanticsLabel: context.text(Copy.loading),
                  ),
                FilledButton(
                  onPressed: _busy ? null : _edit,
                  child: Text(context.text(Copy.editTitle)),
                ),
                if (_image case final image?) ...[
                  const SizedBox(height: 16),
                  FutureBuilder<ReceiptImage?>(
                    future: image,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      if (snapshot.data case final receipt?) {
                        return Image(
                          image: ResizeImage(
                            MemoryImage(receipt.bytes),
                            width: 900,
                            height: 440,
                            policy: ResizeImagePolicy.fit,
                          ),
                          semanticLabel: context.text(Copy.receipt),
                          fit: BoxFit.contain,
                          height: 220,
                          errorBuilder: (context, _, _) =>
                              IssueNotice(context.text(Copy.missingReceipt)),
                        );
                      }
                      return IssueNotice(context.text(Copy.missingReceipt));
                    },
                  ),
                ],
                OutlinedButton(
                  onPressed: _busy ? null : _attach,
                  child: Text(
                    context.text(
                      _expense.receiptId == null
                          ? Copy.attachReceipt
                          : Copy.replaceReceipt,
                    ),
                  ),
                ),
                if (_expense.receiptId != null)
                  TextButton(
                    onPressed: _busy ? null : _removeReceipt,
                    child: Text(context.text(Copy.removeReceipt)),
                  ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: _busy ? null : _delete,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  child: Text(context.text(Copy.deleteExpense)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
