import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

const _privateStorage = MethodChannel('expenseflow/private-storage');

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
