part of 'compression.dart';

/// Reads bits, the lowest of each byte first, from input that comes in parts.
final class _BitReader() {
  var _input = Bytes(0);
  var _next = 0;
  var _end = 0;

  /// The next [_count] bits. Those above are 0.
  var _bits = 0;
  var _count = 0;

  /// Goes on with [input] from [start] to [end]. All before is read.
  void feed(Bytes input, int start, int end) {
    _input = input;
    _next = start;
    _end = end;
  }

  bool get isEmpty => _count == 0 && _next == _end;

  /// Whether [count] bits are there, at most 56, or 64 at the
  /// start of a byte.
  bool has(int count) {
    while (_count < count) {
      if (_next == _end) return false;
      _bits |= _input.getUint8(_next++) << _count;
      _count += 8;
    }
    return true;
  }

  /// The next [count] bits, which are there. They stay.
  int peek(int count) => _bits & (1 << count) - 1;

  int take(int count) {
    final result = peek(count);
    _bits >>>= count;
    _count -= count;
    return result;
  }

  /// Skips to the start of a byte.
  void align() => take(_count & 7);
}
