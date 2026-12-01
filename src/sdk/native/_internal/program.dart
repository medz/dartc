import 'dart:_heap/objects.dart' show dataAddress;
import 'dart:convert' show utf8;
import 'dart:ffi' show Int32, Int64, Native;
import 'dart:typed_data' show Uint8List, Uint32List;

/// The path by which the system knows this executable.
String? programFile() {
  final bytes = Uint8List(4096);
  final length = _readProgramPath(bytes);
  return length < 0
      ? null
      : utf8.decode(
          Uint8List.sublistView(bytes, 0, length),
          allowMalformed: true,
        );
}
