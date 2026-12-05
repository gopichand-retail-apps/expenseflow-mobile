import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

import 'ledger_values.dart';

const maxReceiptBytes = 8 * 1024 * 1024;
const maxReceiptPixels = 16000000;

final class ReceiptImage {
  const ReceiptImage._(this.bytes, this.mime, this.sha256Hex);

  final Uint8List bytes;
  final String mime;
  final String sha256Hex;

  static Future<ReceiptImage> validate(Uint8List bytes) async {
    if (bytes.length > maxReceiptBytes) throw LedgerIssue.fileTooLarge;
    bytes = Uint8List.fromList(bytes).asUnmodifiableView();
    const png = [137, 80, 78, 71, 13, 10, 26, 10];
    final String mime;
    if (bytes.length >= png.length &&
        List.generate(
          png.length,
          (index) => bytes[index] == png[index],
        ).every((value) => value)) {
      mime = 'image/png';
    } else if (bytes.length >= 3 &&
        bytes[0] == 255 &&
        bytes[1] == 216 &&
        bytes[2] == 255) {
      mime = 'image/jpeg';
    } else {
      throw LedgerIssue.invalidReceipt;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width < 1 ||
            descriptor.height < 1 ||
            descriptor.width > maxReceiptPixels ||
            descriptor.height > maxReceiptPixels ||
            descriptor.width * descriptor.height > maxReceiptPixels) {
          throw LedgerIssue.invalidReceipt;
        }
        // Decode a reduced frame to reject incomplete payloads without allocating a full image.
        final factor = min(1.0, 128 / max(descriptor.width, descriptor.height));
        final codec = await descriptor.instantiateCodec(
          targetWidth: max(1, (descriptor.width * factor).round()),
          targetHeight: max(1, (descriptor.height * factor).round()),
        );
        try {
          (await codec.getNextFrame()).image.dispose();
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } on Exception {
      throw LedgerIssue.invalidReceipt;
    } finally {
      buffer.dispose();
    }
    return ReceiptImage._(bytes, mime, sha256.convert(bytes).toString());
  }
}
