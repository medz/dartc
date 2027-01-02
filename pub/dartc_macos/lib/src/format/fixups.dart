import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart'
    show ImageError, importedName, isOptionalImport;

/// A word that the loader fills in when the program starts.
sealed class const Fixup() {
  /// The bits other than the distance to the next fixup.
  int get _bits;
}

/// The address of an import, by its number.
final class const Bind(final int import) extends Fixup {
  @override
  int get _bits => 1 << 63 | import;
  @override
  bool operator ==(Object other) => other is Bind && other.import == import;
  @override
  int get hashCode => import;
}

/// An address inside the image, by its distance from the start.
final class const Rebase(final int offset) extends Fixup {
  @override
  int get _bits => offset;
  @override
  bool operator ==(Object other) => other is Rebase && other.offset == offset;
  @override
  int get hashCode => offset;
}

/// The bits that tell how far the next word of a chain is, in units of four
/// bytes.
int chainDistance(int units) => units << 51;

/// The start of the chain in a page that has none.
const noChain = 0xffff;

/// Segment [number] of the image, starting [offset] bytes after it, with the
/// words of [bytes] to fill in.
final class FixedSegment({
  required final int number,
  required final int offset,
  required final Uint8List bytes,
  final int prefix = 0,
  required final Map<int, Fixup> fixups,
}) {
  late final List<int> positions = fixups.keys.toList()..sort();

  int get _length => prefix + bytes.length;

  /// Patch a single page before signing and writing it.
  Iterable<Uint8List> pages(int pageBytes) sync* {
    var index = 0;
    for (var start = 0; start < _length; start += pageBytes) {
      final page = Uint8List(pageBytes);
      final from = max(start, prefix), end = min(start + pageBytes, _length);
      if (from < end) {
        page.setRange(from - start, end - start, bytes, from - prefix);
      }
      final words = ByteData.sublistView(page);
      while (index < positions.length && positions[index] < end) {
        final at = positions[index++];
        final next = positions.elementAtOrNull(index);
        final distance = next == null || next >= end ? 0 : (next - at) ~/ 4;
        words.setUint64(
          at - start,
          fixups[at]!._bits | chainDistance(distance),
          .little,
        );
      }
      yield page;
    }
  }

  /// Where each page's first fixup is, or [noChain].
  List<int> _starts(int pageBytes) {
    final starts = List.filled((_length + pageBytes - 1) ~/ pageBytes, noChain);
    for (final (i, at) in positions.indexed) {
      final next = positions.elementAtOrNull(i + 1);
      if (at < 0 ||
          at % 4 != 0 ||
          at + 8 > (next ?? _length) ||
          at % pageBytes + 8 > pageBytes) {
        throw ImageError(
          'Cannot encode Mach-O pointer at byte ${offset + at}.',
        );
      }
      final page = at ~/ pageBytes;
      if (starts[page] == noChain) starts[page] = at % pageBytes;
    }
    return starts;
  }
}

const _tableHeader = 32, _startsHeader = 22;

/// Where the first of the segments with fixups, which are some of [segments],
/// starts in the table.
int _firstInfo(int segments) => (4 + segments * 4 + 7) & ~7;

/// Where the table tells the start of the chain in each page of the first
/// segment that has any.
int firstChainStarts(int segments) =>
    _tableHeader + _firstInfo(segments) + _startsHeader;

/// Tells the loader where the fixups of [fixed] are and what [imports] name.
///
/// [segments] counts segments without fixups too.
Uint8List fixupTable(
  List<String> imports,
  List<FixedSegment> fixed, {
  required int segments,
  required int pageBytes,
}) {
  final infos = [for (final segment in fixed) _segmentInfo(segment, pageBytes)];
  final infoOffsets = List.filled(segments, 0);
  var end = _firstInfo(segments);
  for (final (i, info) in infos.indexed) {
    infoOffsets[fixed[i].number] = end;
    end += info.length;
  }
  final importsOffset = _tableHeader + end;
  final symbols = importsOffset + imports.length * 4;
  final out = ByteWriter(.little)
    ..u32(0) // Version.
    ..u32(_tableHeader)
    ..u32(importsOffset)
    ..u32(symbols)
    ..u32(imports.length)
    ..u32(1) // Plain imports.
    ..u32(0) // Uncompressed names.
    ..align(8)
    ..u32(segments);
  infoOffsets.forEach(out.u32);
  out.align(8);
  infos.forEach(out.bytes);
  var name = 1;
  for (final text in imports) {
    // libSystem, and whether the program starts without it.
    out.u32(1 | (isOptionalImport(text) ? 1 << 8 : 0) | name << 9);
    name += utf8.encode(importedName(text)).length + 2;
  }
  out.u8(0);
  for (final name in imports.map(importedName)) {
    out.text('_$name', utf8.encode(name).length + 2);
  }
  out.align(8);
  return out.finish();
}

Uint8List _segmentInfo(FixedSegment segment, int pageBytes) {
  final starts = segment._starts(pageBytes);
  final out = ByteWriter(.little)
    ..u32(_startsHeader + starts.length * 2)
    ..u16(pageBytes)
    ..u16(6) // 64-bit pointers holding image offsets.
    ..u64(segment.offset)
    ..u32(0) // No limit on plain values.
    ..u16(starts.length);
  starts.forEach(out.u16);
  out.align(8);
  return out.finish();
}

/// The only words the loader must fill are consecutive import slots.
/// The ordinal and type stay fixed. Each bind advances by one pointer.
Uint8List bindImports(List<String> imports, int segment) {
  final out = ByteWriter(.little)
    ..u8(0x11) // SET_DYLIB_ORDINAL_IMM, libSystem.
    ..u8(0x51) // SET_TYPE_IMM, pointer.
    ..u8(0x70 | segment) // SET_SEGMENT_AND_OFFSET_ULEB.
    ..u8(0);
  for (final name in imports) {
    out
      // SET_SYMBOL_TRAILING_FLAGS_IMM.
      ..u8(isOptionalImport(name) ? 0x41 : 0x40)
      ..bytes(utf8.encode('_${importedName(name)}'))
      ..u8(0)
      ..u8(0x90); // DO_BIND.
  }
  out
    ..u8(0) // DONE.
    ..align(8);
  return out.finish();
}
