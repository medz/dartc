import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

import 'allocation.dart' show ManagedFrame;

part 'call_layout.dart';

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
abstract base class Assembler([final NativeCalls? calls]) {
  final _requests = <int, _Request>{};
  _Request? _pending;

  /// A bound label invalidates the literal. Never infer a byte count
  /// from an instruction elsewhere in the stream or from another edge.
  void noteRequest(String symbol, int sizeRegister, int result, int length) {
    final service = calls?.reservation;
    if (service != null && service.symbol == symbol) {
      if (literalOf(sizeRegister) case final bytes?) {
        _pending = _requests[offset] = _Request(
          bytes,
          offset + length,
          result,
          service.payload,
        );
      }
    }
  }

  /// A gap means some intervening instruction may have accessed or
  /// published the object. No proof crosses a call, branch or bound label.
  void noteResultMove(int before, int destination, int source) {
    final r = _pending;
    if (r == null || before != r.next || source != r.base) return;
    r.base = destination;
    r.next = offset;
  }

  void noteResultStore(int before, int base, int displacement) {
    final r = _pending;
    if (r == null ||
        before != r.next ||
        base != r.base ||
        displacement != r.written ||
        r.written + 8 > r.bytes) {
      return;
    }
    r.written += 8;
    r.next = offset;
  }

  int get offset;
  List<int> get preserved;
  final safepoints = <Safepoint>[];

  /// Saved word registers and spills use positive distances from FP.
  ManagedFrame managedFrame(Map<int, int> saved, int Function(int) distance) =>
      ManagedFrame(safepoints, preserved, saved, distance);

  int _at = -1, _register = -1, _literal = 0;

  /// An immediate stays known through fallthrough instructions that leave
  /// its register alone. Every incoming edge starts at a bound label.
  void noteLiteral(int register, int value) {
    _at = offset;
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

  /// A branch target for clients assembling code through a target package.
  CodeLabel label() => CodeLabel();

  void bind(CodeLabel label) {
    _at = -1;
    _pending = null;
    label._offset = offset;
  }

  void jump(CodeLabel label);
  void call(String symbol);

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
  int readByte(int i) => _chunks[i >>> _shift].$1[i & _mask];

  void append(CodePages source, int from, int end) {
    while (from < end) {
      final at = _next & _mask;
      if (at == 0) _grow();
      final n = end - from < _size - at ? end - from : _size - at;
      source.copy(_tail, at, at + n, from);
      _next += n;
      from += n;
    }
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
