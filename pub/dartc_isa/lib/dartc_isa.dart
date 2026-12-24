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

  void bind(CodeLabel label) => label._offset = offset;

  void jump(CodeLabel label);
  void breakpoint();
  void constant(int register, int value);

  /// Resolves local labels and publishes symbol and relocation positions
  /// in the same layout. [symbols] uses the offsets recorded during emission.
  Assembly finish([Map<String, int> symbols = const {}]);
}

/// Which places hold the same word in straight code, so that nothing copies it
/// again. A place is the number of a register or, below zero, a word of the
/// frame that no address names. All is forgotten after an instruction that
/// nothing here is told of, which positions in the code show.
final class Copies() {
  final _pairs = <(int, int)>[];
  int _end = -1;

  void forget() => _end = -1;

  bool areSame(int now, int a, int b) =>
      _end == now && (_pairs.contains((a, b)) || _pairs.contains((b, a)));

  /// A register that has the word at [place].
  int? registerWith(int now, int place) {
    if (_end != now) return null;
    for (final (a, b) in _pairs) {
      if (a == place && b >= 0) return b;
      if (b == place && a >= 0) return a;
    }
    return null;
  }

  /// The instruction from [before] to [now] copied the word at [from] to [to].
  void copied(int before, int now, int to, int from) {
    if (_end != before) _pairs.clear();
    wrote(_end = before, now, to);
    _pairs.addAll([
      for (final (a, b) in _pairs)
        if (a == from || b == from) (to, a == from ? b : a),
      (to, from),
    ]);
  }

  /// The instruction from [before] to [now] wrote only [place], if any.
  void wrote(int before, int now, [int? place]) {
    if (_end != before) return;
    if (place != null) {
      _pairs.removeWhere((p) => p.$1 == place || p.$2 == place);
    }
    _end = now;
  }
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
