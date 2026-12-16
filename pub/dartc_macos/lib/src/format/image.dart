import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart' show NativeObject;

import 'code_signature.dart';
import 'fixups.dart';
import 'layout.dart';
import 'link_tables.dart';
import 'macho_commands.dart';

/// Places sections and resolves their references, writes the loader's
/// commands and signs the bytes through the end of the link-edit tables.
Uint8List writeMachoImage({
  required MachoKind kind,
  required MachoLayout layout,
  required LinkTables links,
  required int base,
  required int entryOffset,
  required NativeObject code,
  required Map<String, int> symbols,
  required String identifier,
  required Uint8List stubs,
  required Iterable<FixedSegment> segments,
}) {
  final signatureOffset = layout.linkOffset + align16(links.bytes.length);
  final signatureBytes = codeSignatureSize(signatureOffset, identifier);
  final header = ByteWriter(.little);
  writeCommands(
    header,
    kind,
    layout,
    links,
    base: base,
    entryOffset: entryOffset,
    signatureOffset: signatureOffset,
    signatureBytes: signatureBytes,
    uuid: code.buildId,
  );
  final file = Uint8List(signatureOffset + signatureBytes)
    ..setAll(0, header.finish())
    ..setAll(layout.textOffset, code.text.bytes)
    ..setAll(layout.stubsOffset, stubs)
    ..setAll(layout.constantsOffset, code.constants.bytes)
    ..setAll(layout.linkOffset, links.bytes);
  code.relocate(
    file,
    symbols,
    textOffset: layout.textOffset,
    textAddress: layout.textOffset,
    constantsOffset: layout.constantsOffset,
  );
  for (final segment in segments) {
    file.setAll(segment.offset, segment.bytes);
  }
  file.setAll(
    signatureOffset,
    codeSignature(
      Uint8List.sublistView(file, 0, signatureOffset),
      identifier: identifier,
      textBytes: layout.dataConstOffset,
      isMain: kind is MachoExecutable,
    ),
  );
  return file;
}
