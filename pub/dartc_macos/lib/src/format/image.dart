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
ByteImage writeMachoImage({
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
  void place(int offset, Uint8List bytes) {
    header
      ..zeros(offset - header.length)
      ..view(bytes);
  }

  place(layout.textOffset, code.linkedText(symbols, layout.textOffset));
  place(layout.stubsOffset, stubs);
  place(layout.constantsOffset, code.linkedConstants(symbols));
  for (final segment in segments) {
    place(segment.offset, segment.bytes);
  }
  place(layout.linkOffset, links.bytes);
  header.zeros(signatureOffset - header.length);
  return ByteImage(
    signedSections(
      header.image(),
      identifier: identifier,
      textBytes: layout.dataConstOffset,
      isMain: kind is MachoExecutable,
    ),
    signatureOffset + signatureBytes,
  );
}
