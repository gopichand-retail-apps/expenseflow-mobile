import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/ledger_values.dart';

class DeviceDocuments {
  const DeviceDocuments();

  static const _channel = MethodChannel('expenseflow/documents');

  Future<bool> consumeInterruption() async =>
      Platform.isAndroid &&
      (await _channel.invokeMethod<bool>('consumeInterruption') ?? false);

  Future<bool> pickInto(File file, {int? maxBytes, bool image = false}) =>
      _transfer('read', {
        'path': file.path,
        'maxBytes': ?maxBytes,
        'image': image,
      });

  Future<bool> save(File file, {required String mime}) =>
      _transfer('write', {'path': file.path, 'mime': mime});

  Future<bool> _transfer(String method, Map<String, Object> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on PlatformException catch (issue) {
      throw switch (issue.code) {
        'FILE_TOO_LARGE' => LedgerIssue.fileTooLarge,
        'STORAGE_UNAVAILABLE' => LedgerIssue.storageUnavailable,
        _ => LedgerIssue.fileUnavailable,
      };
    }
  }
}
