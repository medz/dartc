part of '../dartc_linux.dart';

/// Where each part of an ELF image is.
///
/// The first segment has the headers, tables for the loader and constants. The
/// second has code and import stubs. The third has import slots and constant
/// objects. Writable objects begin on a new page. They only need a separate
/// file mapping when they have initial bytes.
final class ElfLayout({
  /// The unit of memory protection.
  required final int pageBytes,
  required final int alignment,
  required final int constantAlignment,
  required final int objectAlignment,
  required final int dataAlignment,
  required final int stubBytes,
  required final int headerBytes,

  /// The tables for the loader, by their names, in order.
  required final Map<String, int> tables,
  required final int constantBytes,
  required final int codeBytes,
  required final int importCount,
  required final int fixupBytes,
  required final int dynamicBytes,
  required final int constObjectBytes,
  required final int dataBytes,
  final ElfLayout? pageResidues,
}) {
  late final parts = _place();

  /// The first and the last part of each segment.
  late final ElfPart headers = ElfPart(0, 0, parts['constants']!.end);
  late final ElfPart code = _segment('text', 'fixupCode');
  late final ElfPart constant = _segment('dynamic', 'constObjects');
  late final ElfPart data = parts['data']!;

  ElfPart operator [](String name) => parts[name]!;

  ElfPart _segment(String first, String last) {
    final ElfPart(:offset, :address) = parts[first]!;
    return ElfPart(offset, address, parts[last]!.end - offset);
  }

  Map<String, ElfPart> _place() {
    final result = <String, ElfPart>{};
    var offset = headerBytes, segment = 0;
    void part(String name, int bytes, [int boundary = 16]) {
      offset = aligned(offset, boundary);
      if (pageResidues case final stock?) {
        if (name == 'constants' || name == 'text' || name == 'dynamic') {
          offset += (stock[name].offset - offset) % pageBytes;
        }
      }
      result[name] = ElfPart(offset, offset + segment * pageBytes, bytes);
      offset += bytes;
    }

    tables.forEach(part);
    part('constants', constantBytes, constantAlignment);
    segment++;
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
