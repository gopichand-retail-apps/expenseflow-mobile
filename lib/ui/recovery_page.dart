import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/device_documents.dart';
import '../data/ledger_backup.dart';
import '../data/private_path.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';

class RecoveryPage extends StatefulWidget {
  const RecoveryPage({required this.backup, required this.hasBook, super.key});

  final LedgerBackup backup;
  final bool hasBook;

  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<RecoveryPage> {
  static const _documents = DeviceDocuments();
  bool _busy = false;
  Copy? _status;
  LedgerIssue? _issue;

  Future<void> _run(Future<void> Function(Directory) task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _issue = null;
      _status = null;
    });
    try {
      final directory = await privateTransferDirectory(
        widget.backup.ledgerPath,
      );
      try {
        await task(directory);
      } finally {
        await directory.delete(recursive: true);
      }
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } on FileSystemException {
      if (mounted) setState(() => _issue = LedgerIssue.fileUnavailable);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backUp() async {
    if (!await confirmAction(
          context,
          title: Copy.backupConsentTitle,
          message: Copy.backupConsent,
          action: Copy.chooseDestination,
        ) ||
        !mounted) {
      return;
    }
    await _run((directory) async {
      final date = BusinessDate.fromLocalDate(DateTime.now()).iso;
      final file = File('${directory.path}/expenseflow-$date.efbackup');
      await widget.backup.writeTo(file);
      if (await _documents.save(file, mime: 'application/octet-stream') &&
          mounted) {
        setState(() => _status = Copy.backupSaved);
      }
    });
  }

  Future<void> _restore() => _run((directory) async {
    final file = File('${directory.path}/picked.efbackup');
    if (!await _documents.pickInto(file, maxBytes: maxBackupBytes) ||
        !mounted) {
      return;
    }
    final staged = await widget.backup.stage(file);
    var restored = false;
    try {
      if (!mounted || !await _preview(staged.preview) || !mounted) return;
      await staged.commit();
      restored = true;
    } finally {
      try {
        await staged.close();
      } finally {
        if (restored && mounted) Navigator.pop(context, true);
      }
    }
  });

  Future<bool> _preview(BackupPreview preview) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.text(Copy.restorePreview)),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(preview.bookName),
                Text(
                  context.text(Copy.amount, {
                    'currency': preview.currency.code,
                  }),
                ),
                Text(
                  context.text(Copy.backupCounts, {
                    'expenses': '${preview.expenseCount}',
                    'categories': '${preview.categoryCount}',
                    'receipts': '${preview.receiptCount}',
                  }),
                ),
                for (final entry in preview.totals.entries)
                  Text(
                    '${entry.key.code} ${decimalMinorUnits(entry.key, entry.value)}',
                  ),
                if (widget.hasBook) ...[
                  const SizedBox(height: 12),
                  IssueNotice(context.text(Copy.restoreBlocked)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.text(Copy.cancel)),
            ),
            if (!widget.hasBook)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.text(Copy.restoreConfirm)),
              ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(context.text(Copy.recovery))),
      body: SafeArea(
        child: ReadingWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.hasBook)
                FilledButton(
                  onPressed: _busy ? null : _backUp,
                  child: Text(context.text(Copy.createBackup)),
                ),
              OutlinedButton(
                onPressed: _busy ? null : _restore,
                child: Text(context.text(Copy.chooseBackup)),
              ),
              if (_busy)
                LinearProgressIndicator(
                  semanticsLabel: context.text(Copy.transferring),
                ),
              if (_status case final status?)
                Semantics(liveRegion: true, child: Text(context.text(status))),
              if (_issue case final issue?)
                IssueNotice(issueText(context, issue)),
            ],
          ),
        ),
      ),
    ),
  );
}
