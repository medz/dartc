import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'bytes.dart';
import 'dartc_object.dart';
import 'src/common_archive.dart';

part 'src/elf_headers.dart';
part 'src/elf_object.dart';
part 'src/elf_symbols.dart';

/// A library of one ELF [object] file called [name] that has [symbols].
Uint8List writeElfArchive(
  Uint8List object,
  String name,
  Iterable<String> symbols,
) => writeCommonArchive([(name: name, bytes: object, symbols: symbols)]);

/// ELF machine numbers, relocation codes and the branch to a function
/// whose address is taken in a relocatable object.
enum ElfMachine(
  final int number, {

  /// Minimum alignment of this object's contribution to executable text.
  /// Align the section once, keeping adjacent functions packed.
  required final int textAlignment,
  required final int absoluteRelocation,
  required final int distanceRelocation,
  required final int addend,
  required final List<int> jump,
  required final int jumpOffset,
  required final int jumpRelocation,
}) {
  arm64(
    183,
    textAlignment: 4,
    absoluteRelocation: 257,
    distanceRelocation: 261,
    addend: 0,
    jump: [0, 0, 0, 0x14],
    jumpOffset: 0,
    jumpRelocation: 282,
  ),
  x64(
    62,
    textAlignment: 16,
    absoluteRelocation: 1,
    distanceRelocation: 2,
    addend: -4,
    jump: [0xe9, 0, 0, 0, 0],
    jumpOffset: 1,
    jumpRelocation: 4,
  );

  /// Pack whole, independently callable functions before assigning PCs.
  /// On x64 a different-sized neighbor can fill a partial block exactly.
  /// The end of the pair stays at the same address in either order.
  void packFunctions(List<Fragment> functions) {
    if (this == .arm64) return _groupEntries(functions);
    var offset = 0;
    for (var i = 0; i + 1 < functions.length; i++) {
      final first = functions[i], second = functions[i + 1];
      final size = first.code.length;
      final remaining = -offset % textAlignment;
      if (remaining != 0 &&
          second.code.length == remaining &&
          size != remaining &&
          size > 0 &&
          size <= textAlignment) {
        functions[i] = second;
        functions[i + 1] = first;
      }
      offset += functions[i].code.length;
    }
  }

  // Favor short ARM64 entries within a 32-byte fetch block. A longer
  // body can trade places if both lengths have the same remainder.
  // Intervening functions move by whole blocks for any section address.
  // Estimate the split relative to the start of text. Requiring the C
  // linker to align that start can add padding to the final program.
  void _groupEntries(List<Fragment> functions) {
    const block = 32;
    final split = <int, int>{};
    var offset = 0;
    for (final (i, f) in functions.indexed) {
      final bytes = f.code.length;
      final part = bytes % block;
      if (offset % block + part > block) {
        if (bytes < block) split.putIfAbsent(bytes, () => i);
      } else if (bytes > block) {
        final earlier = split.remove(part);
        if (earlier != null) {
          functions[i] = functions[earlier];
          functions[earlier] = f;
        }
      }
      offset += bytes;
    }
  }
}
