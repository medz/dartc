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

final class _Miss(
  final String symbol,
  final CodeLabel entry,
  final int stores,
  final bool two,
) {
  final resume = CodeLabel(), pc = CodeLabel();
  int? first, second;
}

/// A stream of selected instructions with physical register operands.
/// Targets expose their own arithmetic, conditions and addressing modes.
abstract base class Assembler() {
  int get offset;

  int _at = -1, _register = -1, _literal = 0;
  int _move = -1;

  /// An immediate stays known through fallthrough instructions that leave
  /// its register alone. Every incoming edge starts at a bound label.
  void noteLiteral(int register, int value, {int move = -1}) {
    _at = offset;
    _move = move;
    _register = register;
    _literal = value;
  }

  bool keepLiteral(int before, [int? written]) {
    if (_at != before || _register == written) return false;
    _at = offset;
    return true;
  }

  int? literalOf(int register) =>
      _at == offset && _register == register ? _literal : null;

  int? registerForLiteral(int value) =>
      _at == offset && _literal == value ? _register : null;

  void bind(CodeLabel label) {
    _at = -1;
    _end = -1;
    label._offset = offset;
  }

  void jump(CodeLabel label);
  void call(String symbol);

  /// The call takes over the complete move of its second argument.
  /// A label, another instruction or a different width prevents folding.
  String? foldArgument(int register, int bytes, Map<int, String> targets) {
    if (_move < 0 || offset - _move != bytes) return null;
    final target = targets[literalOf(register)];
    if (target != null) _at = -1;
    return target;
  }

  void callWithLength(String symbol, Map<int, String> targets);

  final _misses = <_Miss>[];
  int _emitted = 0, _end = -1, _base = 0;

  /// The unbound return PC identifies the call until both cold placement
  /// and branch relaxation have assigned byte offsets.
  int callOnMiss(String symbol, CodeLabel miss, int stores, bool two) {
    final site = _Miss(symbol, miss, stores, two);
    bind(site.resume);
    _misses.add(site);
    _base = 0;
    _end = offset;
    return -_misses.length;
  }

  /// Follow a single copy of the object returned in x0 or RAX. A label
  /// or any other intervening instruction ends the initialization.
  void resultMove(int to, int from, int before) {
    if (before == _end && from == 0 && _base == 0) {
      _end = offset;
      _base = to;
    }
  }

  /// A preserved register holds the same value before and after a miss.
  /// Replace its zero in the hit and repeat the store just after the call.
  /// The copied base itself would hold a different value before the move.
  int? initialStore(int source, int base, int field, List<int> preserved) {
    if (_end != offset ||
        _base != base ||
        source == base ||
        !preserved.contains(source)) {
      return null;
    }
    final site = _misses.last;
    if (field == 8 && site.first == null) {
      site.first = source;
    } else if (field == 16 && site.two && site.second == null) {
      site.second = source;
    } else {
      return null;
    }
    return site.stores;
  }

  void storeResult(int source, int field);

  /// After an unconditional transfer there is no fallthrough into a miss.
  void emitMisses() {
    if (_emitted == _misses.length) return;
    final begin = _emitted;
    _emitted = _misses.length;
    for (var i = begin; i < _emitted; i++) {
      final site = _misses[i];
      bind(site.entry);
      call(site.symbol);
      bind(site.pc);
      if (site.first case final source?) storeResult(source, 8);
      if (site.second case final source?) storeResult(source, 16);
      jump(site.resume);
    }
  }

  void endSection() {
    if (_emitted == _misses.length) return;
    final skip = CodeLabel();
    jump(skip);
    bind(skip);
  }

  int Function(int)? placements([int Function(int)? adjust]) {
    if (_misses.isEmpty) return adjust;
    return (position) {
      final pc = position < 0 ? _misses[-position - 1].pc.offset : position;
      return adjust?.call(pc) ?? pc;
    };
  }

  void ret();
  void breakpoint();
  void constant(int register, int value);
  void mov(int destination, int source);

  /// Resolves local labels and publishes symbol and relocation positions
  /// in the same layout. [symbols] uses the offsets recorded during emission.
  Assembly finish([Map<String, int> symbols = const {}]);
}

/// The representation in memory of a 64-bit integer or double register.
/// Narrow loads extend to the full register, stores narrow to this format.
enum Access(final int bytes) {
  i8(1),
  u8(1),
  i16(2),
  u16(2),
  i32(4),
  u32(4),
  i64(8),
  f32(4),
  f64(8),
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

  void setByte(int i, int v) => _chunks[i >>> _shift].$1[i & _mask] = v;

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

/// Multiplier and shift for signed division by a positive immediate.
/// In units of 2^(64+k), round up only once the error on a 63-bit
/// magnitude is at most 1/d. Each step doubles the scale, so at most
/// floor(log2 d) steps suffice. Only the low word of q is needed.
(int, int)? reciprocal(int? d) {
  if (d == null || d <= 1 || d > 0x7fffffff || (d & (d - 1)) == 0) return null;
  const unit = 1 << 32;
  final tail = (unit % d) << 32;
  var q = ((unit ~/ d) << 32) + tail ~/ d, r = tail % d, k = 0;
  while (d - r > 2 << k) {
    q <<= 1;
    r <<= 1;
    if (r >= d) {
      r -= d;
      q++;
    }
    k++;
  }
  return (q + 1, k);
}
