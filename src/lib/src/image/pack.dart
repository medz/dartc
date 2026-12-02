import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';

import 'bytes.dart';

/// Parts one after the other, each aligned to 16, with the offset of each.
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
Packed packObjects(EmittedCode code, {required bool writable}) => packParts({
  for (final MapEntry(key: name, value: object) in code.objects.entries)
    if (object.writable == writable) name: object.bytes,
});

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
  if (bytes.length < alignment + minimumSaving) return bytes.length;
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
  if (bytes.length - end < minimumSaving) return bytes.length;
  if (!rela) {
    for (final MapEntry(key: name, value: at) in offsets.entries) {
      for (final offset in code.objects[name]!.references.keys) {
        final after = at + offset + 8;
        if (end < after) end = after;
      }
    }
  }
  final fileBytes = end == 0 ? alignment : (end + alignment - 1) & -alignment;
  return bytes.length - fileBytes >= minimumSaving ? fileBytes : bytes.length;
}
