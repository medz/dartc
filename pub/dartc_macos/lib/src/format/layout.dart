import 'dart:convert';

import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart'
    show arm64StubBytes, arm64Stubs;
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart'
    show MachoMachine, aligned, writeMachoBuildVersion;
import 'package:dartc_x86_64/dartc_x86_64.dart' show x64StubBytes, x64Stubs;

import 'link_tables.dart';

part 'macho_commands.dart';

/// The code that enters an import through its slot.
extension ImportStubs on MachoMachine {
  int get stubBytes => this == .arm64 ? arm64StubBytes : x64StubBytes;
  Uint8List stubs(List<String> names, int address, int slots) => this == .arm64
      ? arm64Stubs(names, address, slots)
      : x64Stubs(names.length, address, slots);
}

int align16(int value) => aligned(value, 16);

enum FixupEncoding() {
  none,
  bindings,
  chains,
}

/// Where each part of an image is, in the file and from its base address.
///
/// The first segment holds the commands, code, import stubs and constants. The
/// second holds import slots and constant objects, and the third writable
/// objects; each exists only if it has contents. The loader's tables and the
/// signature follow.
final class MachoLayout({
  required final MachoMachine machine,
  required final MachoKind kind,
  required final int textAlignment,
  required final int constantAlignment,
  required final int objectAlignment,
  required final int dataAlignment,
  required final int codeBytes,
  required final int importCount,
  required final int constantBytes,
  required final int constObjectBytes,
  required final int dataBytes,
  required final int dataFileBytes,
  required final bool hasPointers,
}) {
  bool get hasZeroPage => kind is MachoExecutable;
  bool get hasImports => importCount > 0;
  bool get hasObjects => constObjectBytes > 0;
  bool get hasConstants => constantBytes > 0;
  bool get hasDataConst => hasImports || hasObjects;
  bool get hasData => dataBytes > 0;

  /// When only import slots need file bytes, binding the consecutive
  /// pointers directly saves their entire file mapping. In-place chains
  /// still describe the pointers in initialized objects.
  late final FixupEncoding fixups = () {
    if (!hasImports && !hasPointers) return FixupEncoding.none;
    if (!hasPointers && !hasObjects && dataFileBytes == 0) {
      return FixupEncoding.bindings;
    }
    return FixupEncoding.chains;
  }();

  late final header = _header(this);

  // Bundlers rewrite LC_ID_DYLIB with an install path up to MAXPATHLEN.
  late final textOffset = aligned(
    header.end + (kind is MachoLibrary ? 1024 : 0),
    textAlignment,
  );
  int get stubsOffset => textOffset + codeBytes;
  int get textEnd => stubsOffset + importCount * machine.stubBytes;

  int get constantsOffset =>
      hasConstants ? aligned(textEnd, constantAlignment) : textEnd;
  int get constantsEnd => constantsOffset + constantBytes;

  /// The second segment.
  int get dataConstOffset => machine.pageAlign(constantsEnd);
  int get slotsBytes => importCount * 8;
  int get constObjectsOffset =>
      aligned(dataConstOffset + slotsBytes, objectAlignment);
  int get dataConstBytes => hasDataConst
      ? constObjectsOffset + constObjectBytes - dataConstOffset
      : 0;

  /// The third segment.
  int get dataOffset => aligned(
    dataConstOffset + machine.pageAlign(dataConstBytes),
    dataAlignment,
  );

  bool get hasBss => dataFileBytes < dataBytes;

  /// The file offset and virtual offset of the link-edit segment.
  int get linkOffset => fixups == .bindings
      ? dataConstOffset
      : dataOffset + machine.pageAlign(dataFileBytes);
  int get linkAddress => dataOffset + machine.pageAlign(dataBytes);

  /// The number of the first segment after that with the code.
  int get firstData => hasZeroPage ? 2 : 1;

  /// The number of segments.
  int get segments =>
      firstData + 1 + (hasDataConst ? 1 : 0) + (hasData ? 1 : 0);
}
