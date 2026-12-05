import 'dart:convert';
import 'dart:io';

import '../domain/ledger_values.dart';
import 'ledger_archive_format.dart';
import 'ledger_archive_rows.dart';
import 'ledger_backup_v1.dart';
import 'private_path.dart';
import 'sqlite_ledger.dart';

final class BackupPreview {
  const BackupPreview({
    required this.bookName,
    required this.currency,
    required this.categoryCount,
    required this.expenseCount,
    required this.receiptCount,
    required this.totals,
  });

  final String bookName;
  final Currency currency;
  final int categoryCount;
  final int expenseCount;
  final int receiptCount;
  final Map<Currency, int> totals;
}

abstract interface class BackupGateway {
  String get ledgerPath;
  Future<void> writeTo(File file, {ArchiveProgress? progress});
  Future<StagedBackup> stage(File file, {ArchiveProgress? progress});
}

abstract interface class StagedBackup {
  BackupPreview get preview;
  Future<void> commit({ArchiveProgress? progress});
  Future<void> close();
}

final class LedgerBackup implements BackupGateway {
  const LedgerBackup(this.ledger, this.ledgerPath);

  final SqliteLedger ledger;
  @override
  final String ledgerPath;

  @override
  Future<void> writeTo(File file, {ArchiveProgress? progress}) => ledger
      .withArchiveRows((rows) => writeArchive(file, rows, progress: progress));

  @override
  Future<StagedRestore> stage(File file, {ArchiveProgress? progress}) async {
    final version = await _version(file);
    await checkRestoreSpace(await file.length());
    final directory = await privateTransferDirectory(ledgerPath);
    SqliteLedger? staging;
    try {
      staging = await SqliteLedger.open('${directory.path}/staging.sqlite');
      final rows = switch (version) {
        archiveHeader => readArchive(file, progress: progress),
        legacyBackupHeader => readLegacyBackup(file, progress: progress),
        _ => throw LedgerIssue.unsupportedBackup,
      };
      await staging.restoreRows(rows, validating: true);
      final summary = await staging.archiveSummary();
      return StagedRestore._(
        ledger,
        staging,
        directory,
        BackupPreview(
          bookName: summary.book.name,
          currency: summary.book.currency,
          categoryCount: summary.counts['category']!,
          expenseCount: summary.counts['expense']!,
          receiptCount: summary.counts['receipt']!,
          totals: Map.unmodifiable(summary.totals),
        ),
      );
    } catch (_) {
      try {
        await staging?.close();
      } finally {
        await directory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<String> _version(File file) async {
    final input = await file.open();
    try {
      final bytes = await input.read(archiveHeader.length);
      final version = ascii.decode(bytes);
      if (version == archiveHeader || version == legacyBackupHeader) {
        return version;
      }
      if (version.startsWith('ExpenseFlow Backup ')) {
        throw LedgerIssue.unsupportedBackup;
      }
      throw LedgerIssue.invalidBackup;
    } on FormatException {
      throw LedgerIssue.invalidBackup;
    } finally {
      await input.close();
    }
  }
}

final class StagedRestore implements StagedBackup {
  StagedRestore._(this._target, this._staging, this._directory, this.preview);

  final SqliteLedger _target;
  final SqliteLedger _staging;
  final Directory _directory;
  @override
  final BackupPreview preview;

  @override
  Future<void> commit({ArchiveProgress? progress}) async {
    await checkRestoreSpace(
      await File('${_directory.path}/staging.sqlite').length(),
    );
    await _staging.withArchiveRows(
      (rows) => _target.restoreRows(
        rows.read(
          progress: progress,
          total:
              1 +
              preview.categoryCount +
              preview.expenseCount +
              preview.receiptCount,
        ),
      ),
    );
  }

  @override
  Future<void> close() async {
    try {
      await _staging.close();
    } finally {
      await _directory.delete(recursive: true);
    }
  }
}
