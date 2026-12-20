import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'bytes.dart';
import 'dartc_object.dart';

part 'src/elf_archive.dart';
part 'src/elf_headers.dart';
part 'src/elf_object.dart';
part 'src/elf_symbols.dart';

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
  ),
}
