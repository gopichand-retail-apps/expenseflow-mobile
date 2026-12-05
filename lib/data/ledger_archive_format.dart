import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/ledger_values.dart';
import '../domain/receipt.dart';
import 'ledger_archive_rows.dart';
import 'ledger_backup_validation.dart';
import 'schema.dart';

const archiveHeader = 'ExpenseFlow Backup 2\n';
const _maxFrameBytes = 16 * 1024;
const _digestBytes = 32;
const _inputChunkBytes = 64 * 1024;

Future<void> writeArchive(
  File file,
  ArchiveRows rows, {
  ArchiveProgress? progress,
}) async {
  final counts = await rows.counts();
  if (counts['book'] != 1) throw LedgerIssue.noBook;
  final output = await file.open(mode: FileMode.write);
  final digest = _ArchiveDigest();
  final pending = BytesBuilder(copy: false);
  void write(List<int> bytes) {
    digest.input.add(bytes);
    pending.add(bytes);
  }

  Future<void> drain() async {
    if (pending.isNotEmpty) await output.writeFrom(pending.takeBytes());
  }

  void frame(Map<String, Object?> data) {
    final bytes = utf8.encode(jsonEncode(data));
    if (bytes.length > _maxFrameBytes) throw LedgerIssue.invalidBackup;
    write((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
    write(bytes);
  }

  try {
    write(ascii.encode(archiveHeader));
    frame({
      'schema': ledgerSchemaVersion,
      'currencyExponents': currencyExponents,
      'counts': counts,
    });
    final total = counts.values.reduce((a, b) => a + b);
    var done = 0;
    progress?.call(done, total);
    await for (final row in rows.read()) {
      final data = row.fields['data'];
      if (data is Uint8List) {
        if (sha256.convert(data).toString() != row.fields['sha256']) {
          throw LedgerIssue.invalidReceipt;
        }
        frame({...row.fields}..['data'] = data.length);
        await drain();
        digest.input.add(data);
        await output.writeFrom(data);
      } else {
        frame(row.fields);
      }
      done++;
      if (data is Uint8List || done % archiveBatchSize == 0) {
        await drain();
        progress?.call(done, total);
      }
    }
    await drain();
    await output.writeFrom(digest.finish().bytes);
    await output.flush();
    progress?.call(done, total);
  } finally {
    await output.close();
  }
}

Stream<ArchiveRow> readArchive(File file, {ArchiveProgress? progress}) async* {
  final input = await file.open();
  final reader = _ArchiveReader(input);
  try {
    if (ascii.decode(await reader.take(archiveHeader.length)) !=
        archiveHeader) {
      throw LedgerIssue.invalidBackup;
    }
    final manifest = backupObject(await reader.frame(), [
      'schema',
      'currencyExponents',
      'counts',
    ]);
    validateBackupMetadata(manifest, firstSchema: 2);
    final tables = ledgerTables.keys;
    final counts = backupObject(manifest['counts'], tables);
    if (counts['book'] != 1) throw LedgerIssue.invalidBackup;
    var remaining =
        (await input.length()) ~/ 5; // At least a length and a byte per row.
    for (final count in counts.values) {
      if (count is! int || count < 0 || count > remaining) {
        throw LedgerIssue.invalidBackup;
      }
      remaining -= count;
    }
    if ((counts['receipt'] as int) > (counts['expense'] as int)) {
      throw LedgerIssue.invalidBackup;
    }
    final total = counts.values.cast<int>().reduce((a, b) => a + b);
    var done = 0;
    progress?.call(done, total);
    for (final table in tables) {
      for (var index = 0; index < (counts[table] as int); index++) {
        final row = backupObject(await reader.frame(), ledgerTables[table]!);
        if (table == 'receipt') {
          final length = row['data'];
          if (length is! int || length < 1 || length > maxReceiptBytes) {
            throw LedgerIssue.invalidBackup;
          }
          row['data'] = await reader.take(length);
        }
        yield (table: table, fields: await validateBackupRow(table, row));
        done++;
        if (done % archiveBatchSize == 0 || table == 'receipt') {
          progress?.call(done, total);
        }
      }
    }
    await reader.verifyEnd();
    progress?.call(done, total);
  } on FormatException {
    throw LedgerIssue.invalidBackup;
  } finally {
    await input.close();
  }
}

final class _ArchiveReader {
  _ArchiveReader(this.input);
  final RandomAccessFile input;
  final digest = _ArchiveDigest();
  Uint8List _buffer = Uint8List(0);
  int _position = 0;

  Future<Uint8List> take(int length) async {
    final bytes = await _read(length);
    digest.input.add(bytes);
    return bytes;
  }

  Future<Uint8List> _read(int length) async {
    if (_buffer.length - _position >= length) {
      final start = _position;
      _position += length;
      return Uint8List.sublistView(_buffer, start, _position);
    }
    final bytes = Uint8List(length);
    var written = 0;
    while (written < length) {
      if (_position == _buffer.length) {
        _buffer = await input.read(_inputChunkBytes);
        _position = 0;
        if (_buffer.isEmpty) throw LedgerIssue.invalidBackup;
      }
      final available = _buffer.length - _position;
      final remaining = length - written;
      final count = available < remaining ? available : remaining;
      bytes.setRange(written, written + count, _buffer, _position);
      written += count;
      _position += count;
    }
    return bytes;
  }

  Future<Object?> frame() async {
    final length = ByteData.sublistView(await take(4)).getUint32(0);
    if (length < 1 || length > _maxFrameBytes) throw LedgerIssue.invalidBackup;
    return jsonDecode(utf8.decode(await take(length)));
  }

  Future<void> verifyEnd() async {
    final expected = await _read(_digestBytes);
    final actual = digest.finish().bytes;
    if (_position != _buffer.length || await input.readByte() != -1) {
      throw LedgerIssue.invalidBackup;
    }
    for (var index = 0; index < _digestBytes; index++) {
      if (expected[index] != actual[index]) throw LedgerIssue.invalidBackup;
    }
  }
}

final class _ArchiveDigest implements Sink<Digest> {
  late final input = sha256.startChunkedConversion(this);
  late Digest _result;

  Digest finish() {
    input.close();
    return _result;
  }

  @override
  void add(Digest data) => _result = data;

  @override
  void close() {}
}
