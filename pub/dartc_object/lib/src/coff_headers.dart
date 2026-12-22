part of '../coff.dart';

/// The sizes of what objects and images of Windows have.
abstract final class CoffHeaders() {
  static const fileBytes = 20, sectionBytes = 40, relocationBytes = 10;
}

/// What a section holds and how a program can use it.
enum CoffUse(final int flags) {
  code(0x60000020),
  constants(0x40000040),
  data(0xc0000040),
  zeroes(0xc0000080),

  /// Read while the image is loaded, and dropped then.
  loading(0x42000040),
}

void writeCoffHeader(
  ByteWriter out,
  CoffMachine machine, {
  required int sections,
  required int symbolsAt,
  required int symbols,
  int stamp = 0,
  int optionalBytes = 0,
  int flags = 0,
}) => out
  ..u16(machine.number)
  ..u16(sections)
  ..u32(stamp)
  ..u32(symbolsAt)
  ..u32(symbols)
  ..u16(optionalBytes)
  ..u16(flags);

/// The header of the section [name]. Only an object has [relocations] and
/// aligns the section itself. Only an image gives it an [address].
void writeCoffSection(
  ByteWriter out,
  String name,
  CoffUse use, {
  required int fileBytes,
  required int fileAt,
  int memoryBytes = 0,
  int address = 0,
  int relocationsAt = 0,
  int relocations = 0,
  int alignment = 0,
}) {
  final many = relocations >= _manyRelocations;
  out
    ..text(name, 8)
    ..u32(memoryBytes)
    ..u32(address)
    ..u32(fileBytes)
    ..u32(fileAt)
    ..u32(relocationsAt)
    ..u32(0)
    ..u16(many ? _manyRelocations : relocations)
    ..u16(0)
    ..u32(use.flags | alignment.bitLength << 20 | (many ? 1 << 24 : 0));
}

/// From this count on, the first relocation holds the number of all.
const _manyRelocations = 0xffff;
