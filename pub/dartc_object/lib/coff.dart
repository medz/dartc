import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'bytes.dart';
import 'dartc_object.dart';
import 'src/common_archive.dart';

part 'src/coff_archive.dart';
part 'src/coff_headers.dart';
part 'src/coff_object.dart';
part 'src/coff_symbols.dart';
part 'src/coff_unwind.dart';

/// The numbers of a machine and of its relocations in COFF.
enum CoffMachine(
  final int number, {
  required final int textAlignment,
  required final int absolute,
  required final int imageRelative,
  required final int distance,
}) {
  x64(0x8664, textAlignment: 16, absolute: 1, imageRelative: 3, distance: 4),
}
