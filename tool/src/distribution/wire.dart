import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The release stores the SHA-256 padding alongside the input. The native
/// checker can then hash complete blocks without allocating a final block.
final class ResourceWire._(
  final Uint8List bytes,
  final Digest digest,
  final int payloadLength,
) {
  factory raw(Uint8List pool) =>
      ResourceWire._encode('DARTCD01', pool, pool.length);

  factory packed(Uint8List compressed, ResourceWire raw) =>
      ResourceWire._encode('DARTCZ03', compressed, raw.bytes.length);

  factory _encode(String tag, Uint8List payload, int decodedSize) {
    final size = 16 + payload.length;
    final bytes = Uint8List((size + 9 + 63) & ~63);
    final fields = ByteData.sublistView(bytes);
    bytes.setAll(0, ascii.encode(tag));
    fields.setUint64(8, decodedSize, Endian.little);
    bytes.setAll(16, payload);
    final digest = sha256.convert(Uint8List.sublistView(bytes, 0, size));
    bytes[size] = 0x80;
    fields.setUint64(bytes.length - 8, 8 * size, Endian.big);
    return ResourceWire._(bytes, digest, payload.length);
  }
}
