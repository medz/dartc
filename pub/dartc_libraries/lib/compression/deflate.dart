part of 'compression.dart';

/// How hard to look for repetitions.
final class const _Effort(
  /// How many places are tried.
  final int chain,

  /// The length from which on only a quarter of them is.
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
    _Effort(128, 8, 16, 128),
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
  /// after it can be read, but mean nothing.
  final _data = Bytes(2 * _windowOf(_windowBits) + 16);
  final writer = _BlockWriter(
    1 << memoryLevel + 6,
    isFixed: _strategy == .fixed,
  );

  /// The end of the data, the next byte to compress, and where the block began.
  /// The last is negative if that is no longer there.
  var _end = 0;
  var _at = 0;
  var _start = 0;

  // The last place of each hash, and for each place the one before with the
  // same hash. 0 stands for none. Without compression nobody asks for them.
  final int _hashBits = memoryLevel + 7;
  final _last = Bytes(level == 0 ? 0 : 2 << memoryLevel + 7);
  final _before = Bytes(level == 0 ? 0 : 2 * _windowOf(_windowBits));

  /// How much must follow a byte so that no repetition is cut off.
  static const _needed = _mostMatch + _leastMatch + 1;

  /// The repetition at the byte before [_at], if there is one.
  var _oldLength = _leastMatch - 1;
  var _oldPlace = 0;
  var _hasByte = false;

  /// Starts with [dictionary], as if it stood before the data.
  void setDictionary(Bytes dictionary) {
    final length = min(dictionary.length, _window);
    _data.copy(0, dictionary, dictionary.length - length, length);
    _end = _start = length;
    for (; _at < length - 2; _at++) {
      _remember(_at);
    }
    _at = length;
  }

  /// Compresses [input] from [start] to [end], of which a part may wait for
  /// more.
  void add(Bytes input, int start, int end) {
    var from = start;
    while (from < end) {
      if (_end == 2 * _window) _slide();
      final count = min(end - from, 2 * _window - _end);
      _data.copy(_end, input, from, count);
      _end += count;
      from += count;
      _compress(_end - _needed);
    }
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
    if (_effort == null) return;
    _shift(_last);
    _shift(_before);
  }

  /// Moves four places at a time by the window. Those before it become 0.
  void _shift(Bytes places) {
    const halves = 0x0000ffff0000ffff, ones = 0x0000000100000001;
    final window = _window * ones;
    // The bit above a place tells whether it is not less than the window.
    int moved(int two) {
      final left = (two | ones << 16) - window;
      return left & (left >>> 16 & ones) * 0xffff;
    }

    for (var at = 0; at < places.length; at += 8) {
      final four = places.getInt64(at);
      final low = moved(four & halves), high = moved(four >>> 16 & halves);
      places.set64(at, high << 16 | low);
    }
  }

  /// Keeps the three bytes at [place] and gives the last place that may have
  /// the same, or 0.
  int _remember(int place) {
    final bytes = _data.getUint32(place) & 0xffffff;
    final hash = (bytes * 0x9e3779b1 & 0xffffffff) >> 32 - _hashBits;
    final last = _last.getUint16(hash * 2);
    _before.set16((place & _window - 1) * 2, last);
    _last.set16(hash * 2, place);
    return last;
  }

  /// Compresses up to [limit], or further by a repetition.
  void _compress(int limit) {
    final effort = _effort;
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
      final length = _at == 0 ? 0 : _matchingLength(_at - 1, _at);
      if (length >= _leastMatch) {
        writer.addRepetition(length, 1);
        _at += length;
      } else {
        writer.addByte(_data.getUint8(_at++));
      }
      if (writer.isFull) _writeBlock();
    }
  }

  /// Takes every repetition that is found.
  void _takeFirst(int limit, _Effort effort) {
    while (_at < limit) {
      final at = _at;
      var length = 0;
      if (at + _leastMatch <= _end) {
        final place = _remember(at);
        if (place > 0) length = _longest(place, _leastMatch - 1, effort);
      }
      if (length >= _leastMatch) {
        writer.addRepetition(length, at - _place);
        _at += length;
        _rememberUpTo(at + 1);
      } else {
        writer.addByte(_data.getUint8(at));
        _at++;
      }
      if (writer.isFull) _writeBlock();
    }
  }

  void _rememberUpTo(int from) {
    final last = min(_at, _end - _leastMatch + 1);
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
      if (at + _leastMatch <= _end) {
        final place = _remember(at);
        if (place > 0 && oldLength < effort.lazy) {
          length = _longest(place, oldLength, effort);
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

  /// The length of the longest repetition at [_at], of which [place] is the
  /// first candidate, or [least] if none is longer.
  int _longest(int place, int least, _Effort effort) {
    final data = _data;
    final before = _before;
    final at = _at;
    final mask = _window - 1;
    // The window of the decoder may be smaller than ours.
    final first = max(0, at - (1 << _windowBits));
    final most = min(_mostMatch, _end - at);
    final nice = min(effort.nice, most);
    var left = least >= effort.good ? effort.chain >> 2 : effort.chain;
    var best = least;
    if (best >= most) return least;
    var tail = data.getUint16(at + best - 1);
    final head = data.getUint16(at);
    for (
      var from = place;
      from > first;
      from = before.getUint16((from & mask) * 2)
    ) {
      if (data.getUint16(from + best - 1) == tail &&
          data.getUint16(from) == head) {
        final length = _matchingLength(from, at);
        if (length > best) {
          best = length;
          _place = from;
          if (best >= nice) return best;
          tail = data.getUint16(at + best - 1);
        }
      }
      if (--left == 0) break;
    }
    return best;
  }

  /// How many bytes at [from] and [at] are the same.
  int _matchingLength(int from, int at) {
    final data = _data;
    final most = min(_mostMatch, _end - at);
    for (var i = 0; i < most; i += 8) {
      final difference = data.getInt64(from + i) ^ data.getInt64(at + i);
      if (difference != 0) {
        return min(most, i + (trailingZeros(difference) >> 3));
      }
    }
    return most;
  }
}
