part of '../coff.dart';

/// The numbers of the relocations of code. What a word adds to its symbol is in
/// the field that the linker changes.
abstract final class _Arm64Relocation() {
  static const branch = 3, _page = 4, _addition = 6, _access = 7;

  static int of(ByteData words, int at, RelocationKind kind) => switch (kind) {
    .page21 => _page,
    _ when arm64LoadScale(words.getUint32(at, .little)) == null => _addition,
    _ => _access,
  };

  static void add(ByteData words, int at, RelocationKind kind, int value) {
    final word = words.getUint32(at, .little);
    if (kind == .page21) {
      final field = (value & 3) << 29 | (value >> 2 & 0x7ffff) << 5;
      return words.setUint32(at, word & 0x9f00001f | field, .little);
    }
    final field = (value & 0xfff) >> (arm64LoadScale(word) ?? 0);
    words.setUint32(at, word & ~(0xfff << 10) | field << 10, .little);
  }
}

/// A record of `.xdata` for code of [length] bytes. Its codes undo [steps] from
/// the last to the first, one for each instruction. Nothing that ends a
/// function can fail, so no code tells where that is.
Uint8List _arm64Entry(List<FrameStep> steps, int length) {
  const end = 0xe4, nothing = 0xe3;
  final codes = [for (final step in steps.reversed) ..._arm64Code(step), end];
  while (codes.length % 4 != 0) {
    codes.add(nothing);
  }
  final words = codes.length ~/ 4;
  if (length >= 1 << 20 || words > 0xff) {
    throw ImageError('A function of $length bytes has too large a frame.');
  }
  final out = ByteWriter(.little);
  if (words < 32) {
    out.u32(length ~/ 4 | words << 27);
  } else {
    out
      ..u32(length ~/ 4)
      ..u32(words << 16);
  }
  return (out..bytes(Uint8List.fromList(codes))).finish();
}

List<int> _arm64Code(FrameStep step) => switch (step) {
  AllocateStep(:final bytes) when bytes < 512 => [bytes ~/ 16],
  AllocateStep(:final bytes) when bytes < 1 << 15 => _pair(
    0xc000 | bytes ~/ 16,
  ),
  AllocateStep(:final bytes) => [
    0xe0,
    bytes >> 20 & 0xff,
    ..._pair(bytes >> 4 & 0xffff),
  ],
  RecordStep(offset: 0) => const [0xe1],
  RecordStep(:final offset) => [0xe2, offset ~/ 8],
  TouchStep() => const [0xe3],
  SaveStep() => _arm64Save(step),
  PushStep() || VectorStep() => throw ArgumentError.value(step),
};

List<int> _pair(int code) => [code >> 8, code & 0xff];

/// The frame record, one or two of X19 to X28, or one or two of D8 to D15.
/// Two follow each other.
List<int> _arm64Save(SaveStep step) {
  const record = 29, word = 19, double = 40;
  final SaveStep(:first, :second, :offset, :moved) = step;
  final place = moved == 0 ? offset ~/ 8 : moved ~/ 8 - 1;
  if (first == record) return [(moved == 0 ? 0x40 : 0x80) | place];
  final isDouble = first >= double;
  final number = first - (isDouble ? double : word);
  final (code, shift) = switch ((isDouble, second != null, moved != 0)) {
    (false, true, false) => (0xc800, 6),
    (false, true, true) => (0xcc00, 6),
    (false, false, false) => (0xd000, 6),
    (false, false, true) => (0xd400, 5),
    (true, true, false) => (0xd800, 6),
    (true, true, true) => (0xda00, 6),
    (true, false, false) => (0xdc00, 6),
    (true, false, true) => (0xde00, 5),
  };
  return _pair(code | number << shift | place);
}
