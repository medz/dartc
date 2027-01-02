import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart' show MachoMachine;

const _hashBytes = 32;
const _superBlobBytes = 20, _directoryBytes = 88;

int _pages(int length, MachoMachine machine) =>
    machine.pageAlign(length) >> machine.pageBits;

int _identifierBytes(String identifier) => utf8.encode(identifier).length + 1;

/// Where a signature for [identifier] has the hash of the first page.
int signatureHashes(String identifier) =>
    _superBlobBytes + _directoryBytes + _identifierBytes(identifier);

/// The size of the signature of [length] file bytes.
int codeSignatureSize(int length, String identifier, MachoMachine machine) =>
    signatureHashes(identifier) + _pages(length, machine) * _hashBytes;

/// Hash pages as they pass through, then emit the ad-hoc signature.
///
/// [file] is everything before the signature; its first [textBytes] bytes are
/// the executable segment.
Iterable<Uint8List> signedSections(
  ByteImage file, {
  required String identifier,
  required MachoMachine machine,
  required int textBytes,
  required bool isMain,
}) sync* {
  final MachoMachine(:pageBits, :pageBytes) = machine;
  final size = codeSignatureSize(file.length, identifier, machine);
  final hashes = signatureHashes(identifier) - _superBlobBytes;
  final out = ByteWriter(.big)
    // A container with one entry, the code directory.
    ..u32(0xfade0cc0)
    ..u32(size)
    ..u32(1)
    ..u32(0)
    ..u32(_superBlobBytes)
    // The code directory.
    ..u32(0xfade0c02)
    ..u32(size - _superBlobBytes)
    ..u32(0x20400) // Version.
    ..u32(0x20002) // Ad-hoc, made by a linker.
    ..u32(hashes)
    ..u32(_directoryBytes) // Identifier offset.
    ..u32(0) // Special slots.
    ..u32(_pages(file.length, machine))
    ..u32(file.length)
    ..u8(_hashBytes)
    ..u8(2) // SHA-256.
    ..u8(0) // Platform.
    ..u8(pageBits)
    ..zeros(4 + 4 + 4 + 4) // Spare, scatter, team and spare.
    ..u64(0) // 64-bit code limit, unused.
    ..u64(0) // Executable segment start.
    ..u64(textBytes)
    ..u64(isMain ? 1 : 0)
    ..text(identifier, _identifierBytes(identifier));
  // Sections need not end on a signature page.
  final page = Uint8List(pageBytes);
  var used = 0;
  for (final section in file.parts) {
    var start = 0;
    while (start < section.length) {
      final left = section.length - start;
      if (used == 0 && left >= pageBytes) {
        final next = start + pageBytes;
        out.bytes(sha256(Uint8List.sublistView(section, start, next)));
        start = next;
        continue;
      }
      final count = left < pageBytes - used ? left : pageBytes - used;
      page.setRange(used, used + count, section, start);
      used += count;
      start += count;
      if (used == pageBytes) {
        out.bytes(sha256(page));
        used = 0;
      }
    }
    yield section;
  }
  if (used != 0) {
    out.bytes(sha256(Uint8List.sublistView(page, 0, used)));
  }
  yield out.finish();
}
