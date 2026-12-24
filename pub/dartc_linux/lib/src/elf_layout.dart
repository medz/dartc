part of '../dartc_linux.dart';

/// Where each part of an ELF image is.
///
/// Headers, loader tables and constants precede the code and import stubs.
/// Import slots and constant objects share a read-only-after-relocation
/// segment. Writable objects begin on a new page and need a separate file
/// mapping only when they have initial bytes.
final class _ElfLayout({
  /// The unit of memory protection.
  required final int pageBytes,
  required final int alignment,
  required final int constantAlignment,
  required final int objectAlignment,
  required final int dataAlignment,
  required final int stubBytes,
  required final int separateSegments,

  /// The tables for the loader, by their names, in order.
  required final Map<String, int> tables,
  required final int constantBytes,
  required final int codeBytes,
  required final int importCount,
  required final int fixupBytes,
  required final int dynamicBytes,
  required final int constObjectBytes,
  required final int dataBytes,
  final _ElfLayout? pageResidues,
}) {
  late final parts = _place();

  /// The first and the last part of each segment.
  late final ElfPart headers = ElfPart(0, 0, parts['constants']!.end);
  late final ElfPart code = _segment('text', 'fixupCode');
  bool get sharedPage => code.offset == code.address;
  int get segmentCount => sharedPage ? separateSegments - 1 : separateSegments;
  late final ElfPart constant = _segment('dynamic', 'constObjects');
  late final ElfPart data = parts['data']!;

  ElfPart operator [](String name) => parts[name]!;

  ElfPart _segment(String first, String last) {
    final ElfPart(:offset, :address) = parts[first]!;
    return ElfPart(offset, address, parts[last]!.end - offset);
  }

  Map<String, ElfPart> _place() {
    final result = <String, ElfPart>{};
    var offset = 0, segment = 0;
    int start(String name, int boundary) {
      final at = aligned(offset, boundary);
      if (pageResidues case final stock?) {
        if (name == 'constants' || name == 'text' || name == 'dynamic') {
          return at + (stock[name].offset - at) % pageBytes;
        }
      }
      return at;
    }

    void part(String name, int bytes, [int boundary = 16]) {
      offset = start(name, boundary);
      result[name] = ElfPart(offset, offset + segment * pageBytes, bytes);
      offset += bytes;
    }

    void prefix(int count) {
      offset = ElfHeaders.fileBytes + count * ElfHeaders.segmentBytes;
      tables.forEach(part);
      part('constants', constantBytes, constantAlignment);
    }

    // A load maps entire pages. If code starts in the first file page
    // even with separate headers, its RX mapping already contains the
    // whole prefix. Drop the alias without making any new page executable.
    // 4 KiB is the smallest Linux page on both targets.
    prefix(separateSegments);
    if (codeBytes != 0 && start('text', alignment) < 4096) {
      prefix(separateSegments - 1);
    } else {
      segment++;
    }
    part('text', codeBytes, alignment);
    part('stubs', importCount * stubBytes);
    part('fixupCode', fixupBytes, 1);
    segment++;
    part('dynamic', dynamicBytes);
    part('slots', importCount * 8);
    part('constObjects', constObjectBytes, objectAlignment);
    if (dataBytes == 0) {
      result['data'] = ElfPart(
        aligned(offset, dataAlignment),
        aligned(result['constObjects']!.addressEnd, pageBytes),
        0,
      );
    } else {
      segment++;
      part('data', dataBytes, dataAlignment);
    }
    return result;
  }

  /// Where the memory that only relocations change ends.
  int get constantEnd => aligned(constant.addressEnd, pageBytes);
}
