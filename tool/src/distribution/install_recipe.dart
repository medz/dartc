import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/native.dart';

import 'image_sections.dart';
import 'resource.dart';

/// Encodes the differences between the raw FFI library and the directly
/// loadable, prelinked compiler. Both files come from the release linker.
Uint8List installationRecipe(
  Target target,
  EmittedCode native,
  ResourceHost host, {
  required Uint8List rawLibrary,
  required Uint8List linkedLibrary,
}) {
  final image = _RecipeBuilder(target, native, host, rawLibrary, linkedLibrary);
  return image.encode();
}

extension on BytesBuilder {
  void unsigned(int value) {
    while (value >= 128) {
      addByte((value & 127) | 128);
      value >>>= 7;
    }
    addByte(value);
  }

  void signed(int value) => unsigned((value << 1) ^ (value >> 63));

  void block(Uint8List bytes) {
    unsigned(bytes.length);
    add(bytes);
  }
}

final class _Differences() {
  final bytes = BytesBuilder();
  int last = 0;

  void add(int value) {
    bytes.signed(value - last);
    last = value;
  }
}

final class _RecipeBuilder(
  final Target target,
  final EmittedCode native,
  final ResourceHost host,
  final Uint8List raw,
  final Uint8List ready,
) {
  late final old = imageSections(raw), sections = imageSections(ready);
  late final compact = ByteData.sublistView(raw);
  late final file = ByteData.sublistView(ready);
  late final literals = Uint8List.fromList(ready);
  bool get mac => target.system == OperatingSystem.macos;
  String get code => mac ? '__TEXT,__text' : '.text';
  String get ro => mac ? '__TEXT,__const' : '.rodata';
  ImageSection get objects =>
      sections[mac ? '__DATA_CONST,__const' : '.data.rel.ro']!;
  ImageSection get writable => sections[mac ? '__DATA,__data' : '.data']!;

  final sites = BytesBuilder(), textChanges = BytesBuilder();
  final low = _Differences(), high = _Differences();
  final addresses = _Differences(),
      types = _Differences(),
      addends = _Differences();

  Uint8List encode() {
    _text();
    _objects();
    final tables = _constants();
    final rela = sections['.rela.dyn'];
    if (rela != null) _relocations(rela);
    final source = old[ro]!, symbols = host.symbols.length;
    final relative = source.size - symbols * 4;
    final out = BytesBuilder()
      ..add([0x44, 0x50, 0x4c, 0x49, 2])
      ..add(sha256.convert(ready).bytes);
    for (final field in [
      ready.length,
      mac ? 1 : 0,
      symbols,
      old[code]!.offset,
      old[code]!.address,
      sections[code]!.offset,
      sections[code]!.address,
      native.text.length,
      source.offset + relative,
      source.address + relative,
      sections[ro]!.offset,
      sections[ro]!.address,
      objects.offset,
      objects.address,
      writable.offset,
      writable.address,
      writable.size,
      RelocationKind.values.length,
      tables,
      rela?.offset ?? 0,
      (rela?.size ?? 0) ~/ 24,
      host.refsOffset,
      host.refsLength,
    ]) {
      out.unsigned(field);
    }
    for (final field in [
      sites,
      textChanges,
      _sparseLiterals(),
      low.bytes,
      high.bytes,
      addresses.bytes,
      types.bytes,
      addends.bytes,
    ]) {
      out.block(field.takeBytes());
    }
    return out.takeBytes();
  }

  void _text() {
    final from = old[code]!.offset, to = sections[code]!.offset;
    final previous = Int64List(RelocationKind.values.length);
    var last = 0;
    for (final relocation in native.relocations) {
      final at = relocation.offset, kind = relocation.kind.index;
      final delta =
          file.getUint32(to + at, .little) -
          compact.getUint32(from + at, .little);
      if (delta == 0) continue;
      sites.unsigned((at - last) * RelocationKind.values.length + kind);
      textChanges.signed(delta - previous[kind]);
      last = at;
      previous[kind] = delta;
    }
    literals.fillRange(to, to + native.text.length, 0);
  }

  void _objects() {
    var mutable = writable.offset, constant = objects.offset;
    for (final object in native.objects.values) {
      final at = ((object.writable ? mutable : constant) + 15) & ~15;
      final end = at + object.bytes.length;
      if (object.writable) {
        mutable = end;
      } else {
        constant = end;
      }
      final stored = object.writable
          ? end.clamp(0, writable.offset + writable.size)
          : end;
      if (stored > at) literals.fillRange(at, stored, 0);
      if (!mac) continue;
      for (final word in object.references.keys.toList()..sort()) {
        low.add(file.getUint32(at + word, .little));
        high.add(file.getUint32(at + word + 4, .little));
      }
    }
  }

  int _constants() {
    var end = sections[ro]!.offset;
    for (final bytes in native.constants.values) {
      final at = (end + 15) & ~15;
      end = at + bytes.length;
      literals.fillRange(at, end, 0);
    }
    // The resource omits the linker's own build ID. Its bytes stay literal.
    if (native.includesBuildId) end = ((end + 15) & ~15) + 16;
    final tables = (end + 15) & ~15;
    for (final entries in native.tables.values) {
      final at = (end + 15) & ~15;
      end = at + 4 * entries.length;
      literals.fillRange(at, end, 0);
    }
    return tables;
  }

  void _relocations(ImageSection region) {
    final end = region.offset + region.size;
    for (var at = region.offset; at < end; at += 24) {
      addresses.add(file.getUint64(at, .little));
      types.add(file.getUint64(at + 8, .little));
      addends.add(file.getInt64(at + 16, .little));
    }
    literals.fillRange(region.offset, end, 0);
  }

  BytesBuilder _sparseLiterals() {
    final out = BytesBuilder();
    var lastEnd = 0, start = 0, at = 0;
    void emit(int end) {
      if (start == end) return;
      out
        ..unsigned(start - lastEnd)
        ..block(Uint8List.sublistView(literals, start, end));
      lastEnd = end;
    }

    while (at < literals.length) {
      if (literals[at] != 0) {
        at++;
        continue;
      }
      final zeros = at;
      do {
        at++;
      } while (at < literals.length && literals[at] == 0);
      if (at - zeros >= 32) {
        emit(zeros);
        start = at;
      }
    }
    emit(at);
    return out;
  }
}
