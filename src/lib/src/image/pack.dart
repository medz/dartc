import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';

import 'bytes.dart';

/// Parts one after the other, with the offset of each.
typedef Packed = ({Uint8List bytes, Map<String, int> offsets});

Packed packParts(Map<String, Uint8List> parts) {
  final out = ByteWriter(.little), offsets = <String, int>{};
  for (final MapEntry(key: name, value: bytes) in parts.entries) {
    out.align(16);
    offsets[name] = out.length;
    out.bytes(bytes);
  }
  return (bytes: out.finish(), offsets: offsets);
}

/// The objects of [code] that are writable, or those that are not.
Packed packObjects(
  EmittedCode code, {
  required bool writable,
  bool packDartConstants = false,
}) {
  final out = ByteWriter(.little), offsets = <String, int>{};
  var nextObject = 0;
  for (final MapEntry(key: name, value: object) in code.objects.entries) {
    if (object.writable != writable) continue;
    if (out.length < nextObject) out.zeros(nextObject - out.length);
    final compact = packDartConstants && object.packDartConstant;
    out.align(compact ? 8 : 16);
    offsets[name] = out.length;
    // Consecutive Dart objects keep distinct address-based identity hashes.
    nextObject = compact ? out.length + 16 : 0;
    out.bytes(object.bytes);
  }
  return (bytes: out.finish(), offsets: offsets);
}

/// The initialized prefix of the last load segment. ELF stores relocation
/// addends in RELA. Mach-O reads the links for its chained fixups from the file.
int backedDataBytes(
  EmittedCode code,
  Packed data,
  int alignment, {
  bool rela = false,
}) {
  final (:bytes, :offsets) = data;
  // One ELF section header and its name account for up to 72 bytes.
  final minimumSaving = rela ? 72 : alignment;
  if (rela && bytes.length < alignment + minimumSaving) return bytes.length;
  var end = bytes.length;
  final words = bytes.buffer.asUint64List(bytes.offsetInBytes, end ~/ 8);
  while ((end & 7) != 0 && bytes[end - 1] == 0) {
    end--;
  }
  if ((end & 7) == 0) {
    while (end > 0 && words[end ~/ 8 - 1] == 0) {
      end -= 8;
    }
  }
  if (!rela) {
    for (final MapEntry(key: name, value: at) in offsets.entries) {
      for (final offset in code.objects[name]!.references.keys) {
        final after = at + offset + 8;
        if (end < after) end = after;
      }
    }
  }
  final fileBytes = end == 0 && rela
      ? alignment
      : (end + alignment - 1) & -alignment;
  final originalBytes = rela
      ? bytes.length
      : (bytes.length + alignment - 1) & -alignment;
  return originalBytes - fileBytes >= minimumSaving ? fileBytes : bytes.length;
}
