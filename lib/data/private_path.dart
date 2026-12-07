import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../domain/ledger_values.dart';

const _privateStorage = MethodChannel('expenseflow/private-storage');

Future<void> checkRestoreSpace(int payloadBytes) async {
  if (!Platform.isAndroid) return;
  // The existing archive/staged DB already occupies space. Allow for the next
  // SQLite copy, page/index overhead and a rollback journal on the same volume.
  final bytes = payloadBytes + math.max(8 * 1024 * 1024, payloadBytes ~/ 4);
  try {
    if (await _privateStorage.invokeMethod<bool>('hasRestoreSpace', {
          'bytes': bytes,
        }) !=
        true) {
      throw LedgerIssue.storageUnavailable;
    }
  } on PlatformException {
    throw LedgerIssue.storageUnavailable;
  }
}

Future<String> privateLedgerPath() async {
  final directory = Platform.isIOS
      ? await _privateStorage.invokeMethod<String>('prepareLedgerDirectory')
      : await getDatabasesPath();
  if (directory == null || directory.isEmpty) {
    throw const FileSystemException('Private ledger directory unavailable');
  }
  return '$directory/expenseflow.sqlite';
}

Future<Directory> privateTransferDirectory(String ledgerPath) async {
  final root = Directory(
    '${File(ledgerPath).parent.path}/expenseflow-transfer',
  );
  await root.create(recursive: true);
  return root.createTemp('transfer-');
}

Future<void> clearAbandonedTransfers(String ledgerPath) async {
  final root = Directory(
    '${File(ledgerPath).parent.path}/expenseflow-transfer',
  );
  if (!await root.exists()) return;
  await for (final entry in root.list(followLinks: false)) {
    if (entry is Directory &&
        entry.uri.pathSegments.any((part) => part.startsWith('transfer-'))) {
      await entry.delete(recursive: true);
    }
  }
}
