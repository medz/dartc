part of '../elf.dart';

/// The sizes of what ELF files have.
abstract final class ElfHeaders() {
  static const fileBytes = 64, segmentBytes = 56, sectionBytes = 64;
  static const relocationBytes = 24;
}

/// Writes the header of a file, whose last section has the names of all.
void _writeElfHeader(
  ByteWriter out, {
  required int type,
  required int machine,
  required int entry,
  required int segments,
  required int sectionsAt,
  required int sections,
}) => out
  ..bytes([0x7f, 0x45, 0x4c, 0x46, 2, 1, 1])
  ..zeros(9)
  ..u16(type)
  ..u16(machine)
  ..u32(1)
  ..u64(entry)
  ..u64(segments == 0 ? 0 : ElfHeaders.fileBytes)
  ..u64(sectionsAt)
  ..u32(0)
  ..u16(ElfHeaders.fileBytes)
  ..u16(segments == 0 ? 0 : ElfHeaders.segmentBytes)
  ..u16(segments)
  ..u16(ElfHeaders.sectionBytes)
  ..u16(sections)
  ..u16(sections - 1);

void writeElfSegment(
  ByteWriter out, {
  required int type,
  required int flags,
  required int offset,
  required int address,
  required int fileBytes,
  required int memoryBytes,
  required int alignment,
}) => out
  ..u32(type)
  ..u32(flags)
  ..u64(offset)
  ..u64(address)
  ..u64(address)
  ..u64(fileBytes)
  ..u64(memoryBytes)
  ..u64(alignment);

void _writeElfSection(
  ByteWriter out, {
  required int name,
  required int type,
  required int flags,
  required int address,
  required int offset,
  required int bytes,
  required int alignment,
  int link = 0,
  int info = 0,
  int entryBytes = 0,
}) => out
  ..u32(name)
  ..u32(type)
  ..u64(flags)
  ..u64(address)
  ..u64(offset)
  ..u64(bytes)
  ..u32(link)
  ..u32(info)
  ..u64(alignment)
  ..u64(entryBytes);

/// Where a part of a file is, and where it is loaded.
final class ElfPart(final int offset, final int address, final int bytes) {
  int get end => offset + bytes;
  int get addressEnd => address + bytes;
}

/// ELF64 objects and loadable files use the same section directory. Allocate
/// indices as sections are added, then resolve links once all names are known.
final class ElfFile(
  final ElfMachine machine, {
  final int segments = 0,
  int loadedEnd = ElfHeaders.fileBytes,
  final int entry = 0,
}) {
  int _end = loadedEnd;
  final _extra = <ByteSection>[];
  final _names = ElfNames();
  final _indices = <String, int>{};
  final _headers = <void Function(ByteWriter)>[];

  int index(String name) => _indices[name]!;

  void section(
    String name,
    int type,
    int flags,
    ElfPart part, {
    String? link,
    int info = 0,
    int entryBytes = 0,
    int alignment = 16,
  }) {
    final at = _names[name];
    _indices[name] = _indices.length + 1;
    _headers.add(
      (out) => _writeElfSection(
        out,
        name: at,
        type: type,
        flags: flags,
        address: part.address,
        offset: part.offset,
        bytes: part.bytes,
        alignment: alignment,
        link: link == null ? 0 : index(link),
        info: info,
        entryBytes: entryBytes,
      ),
    );
  }

  /// A section whose file position is independent of any loaded address.
  void append(
    String name,
    int type,
    Uint8List bytes, {
    int flags = 0,
    String? link,
    int info = 0,
    int entryBytes = 0,
    int alignment = 1,
  }) {
    _end += -_end % alignment;
    section(
      name,
      type,
      flags,
      ElfPart(_end, 0, bytes.length),
      link: link,
      info: info,
      entryBytes: entryBytes,
      alignment: alignment,
    );
    _extra.add((_end, [bytes]));
    _end += bytes.length;
  }

  ByteImage finish([Iterable<ByteSection> loaded = const []]) {
    _names['.shstrtab'];
    append('.shstrtab', 3, _names.finish());
    _end += -_end % 8;
    final header = ByteWriter(.little);
    _writeElfHeader(
      header,
      type: segments == 0 ? 1 : 3,
      machine: machine.number,
      entry: entry,
      segments: segments,
      sectionsAt: _end,
      sections: _indices.length + 1,
    );
    final directory = ByteWriter(.little)..zeros(ElfHeaders.sectionBytes);
    for (final write in _headers) {
      write(directory);
    }
    return ByteImage.layout(
      _end + directory.length,
      <ByteSection>[
        (0, [header.finish()]),
      ].followedBy(loaded).followedBy([
        ..._extra,
        (_end, [directory.finish()]),
      ]),
    );
  }
}
