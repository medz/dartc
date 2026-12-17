import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

int symbolAddress(Map<String, int> symbols, String name) =>
    symbols[name] ?? (throw ImageError('No symbol $name.'));

/// The platform assigns the section starts. Symbol values and all
/// distances between them then follow from the in-memory object.
extension ImageSections on NativeObject {
  Map<String, int> addresses({
    required int textAt,
    required int stubsAt,
    required int stubBytes,
    required int constantsAt,
    required int objectsAt,
    required int dataAt,
  }) => {
    for (final (i, name) in externals.indexed) name: stubsAt + i * stubBytes,
    for (final (offsets, start) in [
      (text.symbols, textAt),
      (constants.offsets, constantsAt),
      (readOnly.offsets, objectsAt),
      (data.offsets, dataAt),
    ])
      for (final MapEntry(:key, :value) in offsets.entries) key: start + value,
  };

  /// A link borrows sections that need no patching. The symbolic input
  /// remains available to another link.
  Uint8List linkedConstants(Map<String, int> symbols) {
    if (constants.differences.isEmpty) return constants.bytes;
    final bytes = Uint8List.fromList(constants.bytes);
    final data = ByteData.sublistView(bytes);
    for (final (:offset, :base, :target) in constants.differences) {
      final address = symbolAddress(symbols, target);
      data.setUint32(
        offset,
        _signed(address - symbolAddress(symbols, base), 32, target),
        .little,
      );
    }
    return bytes;
  }

  Uint8List linkedText(Map<String, int> symbols, int textAddress) {
    if (text.relocations.isEmpty) return text.bytes;
    final bytes = Uint8List.fromList(text.bytes);
    final words = ByteData.sublistView(bytes);
    for (final Relocation(:offset, :kind, :symbol, :addend)
        in text.relocations) {
      final base = symbolAddress(symbols, symbol);
      final target = base + addend, at = textAddress + offset;
      switch (kind) {
        case .call26:
          bindArm64Branch(words, offset, target - textAddress, symbol);
        case .page21:
          final word = words.getUint32(offset, .little);
          words.setUint32(
            offset,
            word | arm64PageField(at, target, symbol),
            .little,
          );
        case .pageOffset12:
          // The ADRP selects the page. Scaled accesses can reach beyond it.
          final word = words.getUint32(offset, .little);
          final page = (base + text.pageAddend(offset)) & ~0xfff;
          final scale = arm64LoadScale(word) ?? 0;
          final low = target - page;
          if (low < 0 || low >= 4096 << scale || low % (1 << scale) != 0) {
            throw ImageError('Cannot encode ARM64 offset $low for $symbol.');
          }
          words.setUint32(
            offset,
            (word & ~(0xfff << 10)) | (low >> scale) << 10,
            .little,
          );
        case .call32 || .relative32:
          words.setUint32(
            offset,
            _signed(target - (at + 4), 32, symbol),
            .little,
          );
      }
    }
    return bytes;
  }

  /// One past the last initialized byte. An in-place fixup needs a
  /// file-backed word even if all its bits are initially zero.
  int initializedBytes({required bool inPlace}) {
    final bytes = data.bytes;
    var end = bytes.length;
    while (end & 7 != 0 && bytes[end - 1] == 0) {
      end--;
    }
    if (end & 7 == 0) {
      final words = ByteData.sublistView(bytes);
      while (end > 0 && words.getUint64(end - 8, .little) == 0) {
        end -= 8;
      }
    }
    if (inPlace) {
      for (final offset in data.pointers.keys) {
        if (end < offset + 8) end = offset + 8;
      }
    }
    return end;
  }
}

int _signed(int value, int bits, String symbol) {
  final limit = 1 << (bits - 1);
  if (value < -limit || value >= limit) {
    throw ImageError('$symbol is out of reach.');
  }
  return value & ((1 << bits) - 1);
}
