/// What the assemblers of all instruction sets have in common.
library;

import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

/// A position in one instruction stream, bound once, in bytes.
final class CodeLabel() {
  late final int _offset;
  int get offset => _offset;
}

/// The finished section and, if any instructions grew, the map from the
/// original byte positions of return addresses and other metadata.
final class Assembly(
  final TextSection text, {
  final int Function(int)? finalOffset,
});

/// A stream of selected instructions with physical register operands.
/// Targets expose their own arithmetic, conditions and addressing modes.
abstract base class Assembler() {
  int get offset;
  final safepoints = <Safepoint>[];

  /// A branch target for clients assembling code through a target package.
  CodeLabel label() => CodeLabel();

  void bind(CodeLabel label) => label._offset = offset;

  void jump(CodeLabel label);
  void breakpoint();
  void constant(int register, int value);

  /// Resolves local labels and publishes symbol and relocation positions
  /// in the same layout. [symbols] uses the offsets recorded during emission.
  Assembly finish([Map<String, int> symbols = const {}]);
}

/// Mutable text during emission and branch relaxation. Bytes and A64
/// words occupy their actual width. Offsets stay valid as the code grows.
final class CodePages() {
  static const _shift = 14, _size = 1 << _shift, _mask = _size - 1;
  final _chunks = <(Uint8List, ByteData)>[];
  int _next = 0;
  int get length => _next;
  late Uint8List _tail;
  late ByteData _data;

  void _grow() {
    _tail = Uint8List(_size);
    _data = ByteData.sublistView(_tail);
    _chunks.add((_tail, _data));
  }

  void byte(int x) {
    final offset = _next & _mask;
    if (offset == 0) {
      _grow();
    }
    _tail[offset] = x;
    _next++;
  }

  void word(int x) {
    final offset = _next & _mask;
    if (offset == 0) {
      _grow();
    }
    _data.setUint32(offset, x, .little);
    _next += 4;
  }

  int readWord(int i) => _chunks[i >>> _shift].$2.getUint32(i & _mask, .little);
  void setWord(int i, int v) =>
      _chunks[i >>> _shift].$2.setUint32(i & _mask, v, .little);

  void copy(Uint8List out, int start, int end, int source) {
    while (start < end) {
      final page = _chunks[source >>> _shift].$1;
      final skip = source & _mask;
      final n = end - start < _size - skip ? end - start : _size - skip;
      out.setRange(start, start + n, page, skip);
      start += n;
      source += n;
    }
  }

  Uint8List bytes() {
    final result = Uint8List(length);
    copy(result, 0, length, 0);
    return result;
  }
}
