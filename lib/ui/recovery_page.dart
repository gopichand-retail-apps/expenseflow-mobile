import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/device_documents.dart';
import '../data/ledger_backup.dart';
import '../data/private_path.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';

class RecoveryPage extends StatefulWidget {
  const RecoveryPage({
    required this.backup,
    required this.hasBook,
    this.documents = const DeviceDocuments(),
    super.key,
  });

  final BackupGateway backup;
  final bool hasBook;
  final DeviceDocuments documents;

  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<RecoveryPage> {
  bool _busy = false;
  bool _cancelRequested = false;
  Copy? _phase;
  double? _progress;
  Copy? _status;
  LedgerIssue? _issue;

  void _showPhase(Copy? phase) {
    if (mounted) {
      setState(() {
        _phase = phase;
        _progress = null;
      });
    }
  }

  void _rowsProcessed(int done, int total) {
    if (_cancelRequested) throw const _RecoveryCanceled();
    if (mounted) setState(() => _progress = done / total);
  }

  Future<void> _run(Future<void> Function(Directory) task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _issue = null;
      _status = null;
      _cancelRequested = false;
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
    } on _RecoveryCanceled {
      if (mounted) setState(() => _status = Copy.transferCanceled);
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } on FileSystemException catch (error) {
      if (mounted) {
        setState(() => _issue = fileSystemIssue(error));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _phase = null;
        });
      }
    }
  }

  Future<void> _backUp() async {
    setState(() {
      _issue = null;
      _status = null;
    });
    if (!await confirmAction(
          context,
          title: Copy.backupConsentTitle,
          message: Copy.backupConsent,
          action: Copy.chooseDestination,
        ) ||
        !mounted) {
      if (mounted) setState(() => _status = Copy.transferCanceled);
      return;
    }
    await _run((directory) async {
      final date = BusinessDate.fromLocalDate(DateTime.now()).iso;
      final file = File('${directory.path}/expenseflow-$date.efbackup');
      _showPhase(Copy.preparingBackup);
      await widget.backup.writeTo(file, progress: _rowsProcessed);
      if (!mounted) return;
      _showPhase(Copy.savingBackup);
      final saved = await widget.documents.save(
        file,
        mime: 'application/octet-stream',
      );
      if (mounted) {
        setState(
          () => _status = saved ? Copy.backupSaved : Copy.transferCanceled,
        );
      }
    });
  }

  Future<void> _restore() => _run((directory) async {
    final file = File('${directory.path}/picked.efbackup');
    _showPhase(Copy.copyingBackup);
    final picked = await widget.documents.pickInto(file);
    if (!mounted) return;
    if (!picked) {
      setState(() => _status = Copy.transferCanceled);
      return;
    }
    _showPhase(Copy.checkingBackup);
    final staged = await widget.backup.stage(file, progress: _rowsProcessed);
    var restored = false;
    try {
      await file.delete();
      _showPhase(null);
      if (!mounted) return;
      if (!await _preview(staged.preview) || !mounted) {
        if (mounted) setState(() => _status = Copy.transferCanceled);
        return;
      }
      _showPhase(Copy.restoringBackup);
      await staged.commit(progress: _rowsProcessed);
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
                  '${context.text(Copy.defaultCurrency)} · ${preview.currency.code}',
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
              if (_phase case final phase?) ...[
                Semantics(liveRegion: true, child: Text(context.text(phase))),
                LinearProgressIndicator(
                  value: _progress,
                  semanticsLabel: context.text(phase),
                ),
                if (phase == Copy.preparingBackup ||
                    phase == Copy.checkingBackup ||
                    phase == Copy.restoringBackup)
                  TextButton(
                    onPressed: _cancelRequested
                        ? null
                        : () => setState(() => _cancelRequested = true),
                    child: Text(context.text(Copy.cancel)),
                  ),
              ],
              if (_status case final status?)
                Semantics(liveRegion: true, child: Text(context.text(status))),
              if (_issue case final issue?)
                IssueNotice(
                  issue == LedgerIssue.storageUnavailable
                      ? context.text(Copy.recoveryStorageUnavailable)
                      : issueText(context, issue),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

final class _RecoveryCanceled implements Exception {
  const _RecoveryCanceled();
}
