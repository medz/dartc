import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';

/// Code that cannot become an executable: always a compiler bug.
final class ImageError(final String message) implements Exception {
  @override
  String toString() => 'ImageError: $message';
}

/// Fills in the symbol addresses of [text], which will be loaded at [address].
///
/// [symbols] gives each symbol's final address.
void relocate(
  Uint8List text,
  int address,
  Iterable<Relocation> relocations,
  Map<String, int> symbols,
) {
  final words = ByteData.sublistView(text);
  for (final Relocation(:offset, :kind, :symbol, :addend) in relocations) {
    final base = symbols[symbol] ?? (throw ImageError('No symbol $symbol.'));
    final target = base + addend;
    final at = address + offset;
    final word = words.getUint32(offset, .little);
    final bits = switch (kind) {
      .call26 => _signed((target - at) >> 2, 26, symbol),
      .page21 => pageField(at, target, symbol),
      .pageOffset12 => ((target & 0xfff) >> (arm64LoadScale(word) ?? 0)) << 10,
      .call32 || .relative32 => _signed(target - (at + 4), 32, symbol),
    };
    words.setUint32(offset, word | bits, .little);
  }
}

/// The scale of the unsigned immediate in an ARM64 load or store.
int? arm64LoadScale(int instruction) {
  if (instruction & 0x3b000000 != 0x39000000) return null;
  // A SIMD load or store of 128 bits scales the field by sixteen.
  return instruction & 0x04800000 == 0x04800000 ? 4 : instruction >>> 30;
}

/// Writes the distance from table [name] to each function, at [offset].
void fillTable(
  Uint8List bytes,
  int offset,
  String name,
  List<String> functions,
  Map<String, int> symbols,
) {
  final words = ByteData.sublistView(bytes);
  for (final (i, function) in functions.indexed) {
    final target =
        symbols[function] ?? (throw ImageError('No symbol $function.'));
    final distance = _signed(target - symbols[name]!, 32, function);
    words.setUint32(offset + i * 4, distance, .little);
  }
}

/// The `adrp` immediate reaching [target]'s page from an instruction at [at].
int pageField(int at, int target, String symbol) {
  final field = _signed((target >> 12) - (at >> 12), 21, symbol);
  return (field & 3) << 29 | (field >> 2) << 5;
}

int _signed(int value, int bits, String symbol) {
  final limit = 1 << (bits - 1);
  if (value < -limit || value >= limit) {
    throw ImageError('$symbol is out of reach.');
  }
  return value & ((1 << bits) - 1);
}
