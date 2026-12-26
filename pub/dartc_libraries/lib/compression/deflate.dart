part of 'compression.dart';

/// How hard to look for repetitions.
final class const _Effort(
  /// How many places are tried.
  final int chain,

  /// The length from which on only a quarter of them is. If the first
  /// repetition is always taken, no place inside a longer one is kept.
  final int good,

  /// The length from which on the next byte is not tried as well, or 0 to
  /// always take the first repetition.
  final int lazy,

  /// The length that ends the search.
  final int nice,
) {
  /// From the fastest to the smallest.
  static const levels = [
    _Effort(4, 4, 0, 8),
    _Effort(6, 5, 0, 16),
    _Effort(12, 6, 0, 32),
    _Effort(16, 4, 4, 16),
    _Effort(32, 8, 16, 32),
    _Effort(64, 8, 16, 128),
    _Effort(256, 8, 32, 128),
    _Effort(1024, 32, 128, 258),
    _Effort(4096, 32, 258, 258),
  ];
}

/// What data is like, which tells how to compress it.
enum Strategy() {
  normal,

  /// Small values, for which short repetitions do not pay.
  filtered,

  /// No repetitions.
  huffmanOnly,

  /// Repetitions of single bytes.
  runs,

  /// Codes that need no description.
  fixed,
}

/// Compresses to blocks of DEFLATE.
final class _Deflater(
  int level,
  final int _windowBits,
  int memoryLevel,
  final Strategy _strategy,
) {
  final _Effort? _effort = level == 0 ? null : _Effort.levels[level - 1];

  final int _window = _windowOf(_windowBits);

  /// The search needs room for a repetition after the window.
  static int _windowOf(int bits) => max(1 << bits, 512);

  /// The data: the last [_window] bytes and what comes after them. Some bytes
  /// after it can be read, but mean nothing. It grows up to two windows.
  var _data = Bytes(_spare);
  static const _spare = 16;
  final writer = _BlockWriter(
    1 << memoryLevel + 6,
    isFixed: _strategy == .fixed,
  );

  /// The end of the data, the next byte to compress, and where the block began.
  /// The last is negative if that is no longer there.
  var _end = 0;
  var _at = 0;
  var _start = 0;

  // The last place of each hash modulo 2^16, and for each place how far back
  // the one before with the same hash is. Without compression nobody asks for
  // them.
  final int _hashShift = 32 - (memoryLevel + 7);
  final _last = Bytes(level == 0 ? 0 : 2 << memoryLevel + 7);
  var _before = Bytes(0);

  /// The place of the first byte of [_data]. It grows as the data moves, and
  /// starts so that a hash without a place is out of reach.
  var _origin = _mostWindow;

  /// How much must follow a byte so that no repetition is cut off.
  static const _needed = _mostMatch + _leastMatch + 1;

  /// The repetition at the byte before [_at], if there is one.
  var _oldLength = _leastMatch - 1;
  var _oldPlace = 0;
  var _hasByte = false;

  /// Starts with [dictionary], as if it stood before the data.
  void setDictionary(Bytes dictionary) {
    final length = min(dictionary.length, _window);
    _widen(length);
    _data.copy(0, dictionary, dictionary.length - length, length);
    _end = _start = length;
    if (_effort != null) {
      for (; _at <= length - _hashed; _at++) {
        _remember(_at);
      }
    }
    _at = length;
  }

  /// Compresses [input] from [start] to [end], of which a part may wait for
  /// more.
  void add(Bytes input, int start, int end) {
    var from = start;
    while (from < end) {
      final room = _data.length - _spare;
      if (_end == room) {
        room < 2 * _window ? _widen(end - from) : _slide();
      }
      final count = min(end - from, _data.length - _spare - _end);
      _data.copy(_end, input, from, count);
      _end += count;
      from += count;
      _compress(_end - _needed);
    }
  }

  /// Makes room for [count] more bytes as far as they are kept.
  void _widen(int count) {
    final room = min(2 * _window, max(2 * _end, _end + count));
    _data = Bytes(room + _spare)..copy(0, _data, 0, _end);
    if (_effort == null) return;
    final places = min(room, _window);
    if (2 * places == _before.length) return;
    _before = Bytes(2 * places)..copy(0, _before, 0, _before.length);
  }

  /// Compresses all that waits. The block that ends then is the last one if
  /// [isLast].
  void finish({required bool isLast}) {
    _compress(_end);
    if (_hasByte) {
      writer.addByte(_data.getUint8(_at - 1));
      _hasByte = false;
    }
    _oldLength = _leastMatch - 1;
    if (isLast || _at > _start) _writeBlock(isLast: isLast);
  }

  void _writeBlock({bool isLast = false}) {
    final end = _hasByte ? _at - 1 : _at;
    if (_effort == null) {
      writer.writeStored(_data, _start, end, isLast: isLast);
    } else {
      writer.writeBlock(_data, _start, end, isLast: isLast);
    }
    _start = end;
  }

  /// Makes room by dropping the first window.
  void _slide() {
    if (_effort == null && _at > _start) _writeBlock();
    final window = _window;
    _data.copy(0, _data, window, _end - window);
    _end -= window;
    _at -= window;
    _start -= window;
    _oldPlace -= window;
    _origin += window;
  }

  /// How many bytes a hash is for. That is one more than [_leastMatch]: a
  /// repetition of three rarely pays, while so many places start with the same
  /// three that a search ends before it comes to the long ones.
  static const _hashed = 4;

  /// Keeps the four bytes at [at] and gives where the last ones with the same
  /// hash are, which can be before all data. A place that is no longer there
  /// counts as another one, and only what the data has there matters.
  int _remember(int at) {
    final hash = _hash(at);
    final place = _origin + at, before = _last.getUint16(hash * 2);
    _before.set16((at & _window - 1) * 2, before);
    _last.set16(hash * 2, place);
    return before;
  }

  int _hash(int at) =>
      (_data.getUint32(at) * 0x9e3779b1 & 0xffffffff) >> (_hashShift & 31);

  /// Compresses up to [limit], or further by a repetition.
  void _compress(int limit) {
    final effort = _effort;
    // Each step takes at least one byte and writes at most one symbol.
    if (effort != null) writer.expect(limit - _at);
    if (effort == null) {
      _at = max(_at, limit);
    } else if (_strategy == .huffmanOnly) {
      while (_at < limit) {
        writer.addByte(_data.getUint8(_at++));
        if (writer.isFull) _writeBlock();
      }
    } else if (_strategy == .runs) {
      _findRuns(limit);
    } else if (effort.lazy == 0) {
      _takeFirst(limit, effort);
    } else {
      _takeBest(limit, effort);
    }
  }

  void _findRuns(int limit) {
    while (_at < limit) {
      final length = _at == 0 ? 0 : _runLength(_at);
      if (length >= _leastMatch) {
        writer.addRepetition(length, 1);
        _at += length;
      } else {
        writer.addByte(_data.getUint8(_at++));
      }
      if (writer.isFull) _writeBlock();
    }
  }

  /// How many bytes at [at] are the same as the one before.
  int _runLength(int at) {
    final most = min(_mostMatch, _end - at), byte = _data.getUint8(at - 1);
    var length = 0;
    while (length < most && _data.getUint8(at + length) == byte) {
      length++;
    }
    return length;
  }

  /// Takes every repetition that is found.
  void _takeFirst(int limit, _Effort effort) {
    while (_at < limit) {
      final at = _at;
      var length = 0;
      if (at + _hashed <= _end) {
        final from = _remember(at);
        length = _longest(from, _leastMatch - 1, effort);
      }
      if (length >= _leastMatch) {
        writer.addRepetition(length, at - _place);
        _at += length;
        if (length <= effort.good) _rememberUpTo(at + 1);
      } else {
        writer.addByte(_data.getUint8(at));
        _at++;
      }
      if (writer.isFull) _writeBlock();
    }
  }

  void _rememberUpTo(int from) {
    final last = min(_at, _end - _hashed + 1);
    for (var i = from; i < last; i++) {
      _remember(i);
    }
  }

  /// Takes a repetition only if the next byte does not start a longer one.
  void _takeBest(int limit, _Effort effort) {
    // A repetition of three bytes that is further back takes more bits.
    const nearby = 4096;
    while (_at < limit) {
      final at = _at;
      final oldLength = _oldLength;
      final oldPlace = _oldPlace;
      var length = _leastMatch - 1;
      if (at + _hashed <= _end) {
        final from = _remember(at);
        // Often no place has these bytes, or it is out of reach.
        final isNear = (_origin + at - from & 0xffff) <= at;
        if (oldLength < effort.lazy && isNear) {
          length = _longest(from, oldLength, effort);
          final isTooShort =
              length <= 5 &&
              (_strategy == .filtered ||
                  length == _leastMatch && at - _place > nearby);
          if (isTooShort || length <= oldLength) length = _leastMatch - 1;
        }
      }
      if (oldLength >= _leastMatch && length <= oldLength) {
        writer.addRepetition(oldLength, at - 1 - oldPlace);
        _at = at - 1 + oldLength;
        _rememberUpTo(at + 1);
        _hasByte = false;
        _oldLength = _leastMatch - 1;
      } else {
        if (_hasByte) writer.addByte(_data.getUint8(at - 1));
        _hasByte = true;
        _oldLength = length;
        _oldPlace = _place;
        _at++;
      }
      if (writer.isFull) _writeBlock();
    }
  }

  /// Where the last search of [_longest] found the repetition.
  var _place = 0;

  /// The length of the longest repetition at [_at], or [least] if none is
  /// longer. [candidate] is the first one to try.
  int _longest(int candidate, int least, _Effort effort) {
    final data = _data;
    final before = _before;
    final at = _at;
    final places = _window - 1;
    // The window of the decoder may be smaller than ours.
    final furthest = min(at, 1 << (_windowBits & 31));
    // A longer repetition has all bytes of the best one, so the chain of any
    // four of them has it as well. [here] is where those are, and the chain
    // whose next place is furthest back leaves out the most.
    var here = _origin + at;
    final most = min(_mostMatch, _end - at);
    final nice = min(effort.nice, most);
    var left = least >= effort.good ? effort.chain >> 2 : effort.chain;
    var best = least;
    if (best >= most) return least;
    // A longer one has the same byte at [best] and before. A word up to there
    // decides for most. Until [best] is 7 it has all of them.
    var near = at + max<int>(0, best - 7);
    var mask = -1 >>> (max(0, 7 - best) * 8 & 63);
    var word = data.getInt64(near);
    // Each place is further back than the one before, or it is no longer there.
    var place = candidate, distance = 0;
    // Without [_Effort.lazy] not all places are kept.
    final skips = effort.lazy != 0;
    if (skips && best >= _hashed) {
      final last = at + best - _hashed + 1;
      final other = _last.getUint16(_hash(last) * 2);
      if ((_origin + last - other & 0xffff) > (here - place & 0xffff)) {
        here = _origin + last;
        place = other;
      }
    }
    while (true) {
      while (true) {
        final next = here - place & 0xffff;
        if (next <= distance || next > furthest) return best;
        distance = next;
        if ((data.getInt64(near - next) ^ word) & mask == 0) break;
        if (--left == 0) return best;
        place = before.getUint16((place & places) * 2);
      }
      final from = at - distance;
      final length = _matchingLength(data, from, at, most);
      if (length > best) {
        best = length;
        _place = from;
        if (best >= nice) return best;
        near = at + max<int>(0, best - 7);
        mask = -1 >>> (max(0, 7 - best) * 8 & 63);
        word = data.getInt64(near);
        if (skips) {
          final first = _origin + from;
          var step = 0;
          for (var i = min(best - _hashed, distance); i >= 0; i--) {
            final to = first + i - before.getUint16((first + i & places) * 2);
            if (to - 1 & 0xffff case final back when back >= step) {
              step = back;
              here = _origin + at + i;
              place = first + i;
            }
          }
        }
      }
      if (--left == 0) return best;
      place = before.getUint16((place & places) * 2);
    }
  }

  /// How many of [most] bytes at [from] and [at] are the same.
  static int _matchingLength(Bytes data, int from, int at, int most) {
    for (var i = 0; i < most; i += 8) {
      final difference = data.getInt64(from + i) ^ data.getInt64(at + i);
      if (difference != 0) {
        return min(most, i + (trailingZeros(difference) >> 3));
      }
    }
    return most;
  }
}
