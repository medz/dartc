import 'dart:typed_data';

import 'package:dartc_object/bytes.dart';

import 'code_signature.dart';
import 'fixups.dart';
import 'layout.dart';
import 'link_tables.dart';
import 'macho_commands.dart';

/// Places resolved sections at their layout addresses, writes the loader's
/// commands and signs the bytes through the end of the link-edit tables.
Uint8List writeMachoImage({
  required MachoKind kind,
  required MachoLayout layout,
  required LinkTables links,
  required int base,
  required int entryOffset,
  required Uint8List uuid,
  required String identifier,
  required Uint8List text,
  required Uint8List stubs,
  required Uint8List constants,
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
    uuid: uuid,
  );
  final file = Uint8List(signatureOffset + signatureBytes)
    ..setAll(0, header.finish())
    ..setAll(layout.textOffset, text)
    ..setAll(layout.stubsOffset, stubs)
    ..setAll(layout.constantsOffset, constants)
    ..setAll(layout.linkOffset, links.bytes);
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
