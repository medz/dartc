import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart' show NativeObject;

import 'code_signature.dart';
import 'fixups.dart';
import 'layout.dart';
import 'link_tables.dart';

/// Where the signature of an image starts, which is of all before it.
int signatureStart(MachoLayout layout, LinkTables links) =>
    layout.linkOffset + align16(links.length);

/// Places sections and resolves their references, writes the loader's
/// commands and signs the bytes through the end of the link-edit tables.
ByteImage writeMachoImage({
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
  final signatureOffset = signatureStart(layout, links);
  final signatureBytes = codeSignatureSize(
    signatureOffset,
    identifier,
    layout.machine,
  );
  final header = ByteWriter(.little);
  writeCommands(
    header,
    layout,
    links,
    base: base,
    entryOffset: entryOffset,
    signatureOffset: signatureOffset,
    signatureBytes: signatureBytes,
    uuid: code.buildId,
  );
  Iterable<ByteSection> sections() sync* {
    yield (0, [header.finish()]);
    yield (layout.textOffset, code.textChunks(symbols, layout.textOffset));
    yield (layout.stubsOffset, [stubs]);
    yield (layout.constantsOffset, code.constantChunks(symbols));
    for (final segment in segments) {
      yield (segment.offset, segment.pages(layout.machine.pageBytes));
    }
    yield (layout.linkOffset, links.parts);
  }

  return ByteImage(
    signedSections(
      ByteImage.layout(signatureOffset, sections()),
      identifier: identifier,
      machine: layout.machine,
      textBytes: layout.dataConstOffset,
      isMain: layout.hasZeroPage,
    ),
    signatureOffset + signatureBytes,
  );
}
