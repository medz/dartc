import 'dart:_heap/machine.dart' show classNumber, load64, load8;
import 'dart:_heap/objects.dart'
    show
        dataAddress,
        loadInt64,
        loadUint8,
        loadUint16,
        storeInt64,
        storeUint8,
        storeUint16,
        storeUint32;
import 'dart:_internal' show ClassID, reachabilityFence;

/// The high bit of each of eight bytes: none is set where all are ASCII.
const _notAscii = 0x8080808080808080;

/// How many bytes of [bits] have their highest bit set, and no other.
int _count(int bits) => (bits >>> 7) * 0x0101010101010101 >>> 56;

/// The character of the whole valid four-byte sequence at [address] + [i],
/// which starts with [first], or 0 if there is none before [end].
int _fourByteCode(int address, int i, int end, int first) {
  if (first > 0xF4 || i + 4 > end) return 0;
  final rest =
      load8(address + i + 1) |
      load8(address + i + 2) << 8 |
      load8(address + i + 3) << 16;
  if (rest & 0xC0C0C0 != 0x808080) return 0;
  final code =
      (first & 0x07) << 18 |
      (rest & 0x3F) << 12 |
      (rest >> 8 & 0x3F) << 6 |
      rest >> 16 & 0x3F;
  return code < 0x10000 || code > 0x10FFFF ? 0 : code;
}

/// Writes [code] into [result] at [j], as two code units from 0x10000.
/// Returns where the next one goes.
int _writeCode(String result, int j, int code) {
  if (code < 0x10000) {
    storeUint16(result, j * 2, code);
    return j + 1;
  }
  storeUint16(result, j * 2, 0xD7C0 + (code >> 10));
  storeUint16(result, j * 2 + 2, 0xDC00 + (code & 0x3FF));
  return j + 2;
}

/// The four bytes of [bytes] as four 16-bit code units, the first lowest.
int _widen(int bytes) {
  final pairs = (bytes | bytes << 16) & 0x0000FFFF0000FFFF;
  return (pairs | pairs << 8) & 0x00FF00FF00FF00FF;
}

@patch
class _Utf8Decoder {
  /// Reads the bytes where they are, a word of eight at a time. ASCII ones
  /// add one each and no flags.
  @patch
  int _scan(Uint8List bytes, int start, int end, String scanTable) {
    final at = dataAddress(bytes);
    var size = 0, flags = 0, i = start;
    for (; i + 8 <= end; i += 8) {
      if (load64(at + i) & _notAscii == 0) {
        size += 8;
        continue;
      }
      final word = load64(at + i);
      // One bit per byte, its highest, for each bit of the bytes.
      final b6 = word << 1 & _notAscii, b5 = word << 2 & _notAscii;
      final b4 = word << 3 & _notAscii, b3 = word << 4 & _notAscii;
      final b2 = word << 5 & _notAscii, b1 = word << 6 & _notAscii;
      final high = word & _notAscii;
      final continuation = high & ~b6, lead = high & b6;
      final four = lead & b5 & b4;
      // C2 and C3 start Latin-1 characters.
      final latin = lead & ~b5 & ~b4 & ~b3 & ~b2;
      // C0, C1 and F5 to FF are illegal: the table tells what they are.
      final illegal =
          latin & ~b1 | four & (b3 | b2 & (b1 | word << 7 & _notAscii));
      if (illegal == 0) {
        size += 8 - _count(continuation) + _count(four);
        if (continuation != 0) flags |= flagExtension;
        if (latin != 0) flags |= flagLatin1;
        if (lead & ~latin != 0) flags |= flagNonLatin1;
        continue;
      }
      for (var k = i; k < i + 8; k++) {
        final t = loadUint8(scanTable, load8(at + k));
        size += t & sizeMask;
        flags |= t;
      }
    }
    for (; i < end; i++) {
      final t = loadUint8(scanTable, load8(at + i));
      size += t & sizeMask;
      flags |= t;
    }
    reachabilityFence(bytes);
    _scanFlags |= flags & flagsMask;
    return size;
  }

  /// Decodes Latin-1 text, which has only ASCII bytes and pairs that start
  /// with C2 or C3, copying runs of ASCII eight bytes at a time.
  @patch
  String decode8(Uint8List bytes, int start, int end, int size) {
    assert(start < end);
    final result = allocateOneByteString(size);
    final at = dataAddress(bytes);
    var i = start, j = 0;
    if (_state == X1) {
      // Half-way though a 2-byte sequence.
      final e = load8(at + i++) ^ 0x80;
      if (e >= 0x40) {
        reachabilityFence(bytes);
        _state = errorMissingExtension;
        _charOrIndex = i - 1;
        return "";
      }
      storeUint8(result, j++, (_charOrIndex << 6) | e);
      _state = accept;
    }
    while (i < end) {
      for (; i + 8 <= end; i += 8, j += 8) {
        final word = load64(at + i);
        if (word & _notAscii != 0) break;
        storeInt64(result, j, word);
      }
      if (i == end) break;
      var byte = load8(at + i++);
      if (byte >= 0x80) {
        if (byte < 0xC0) {
          reachabilityFence(bytes);
          _state = errorUnexpectedExtension;
          _charOrIndex = i - 1;
          return "";
        }
        if (i == end) {
          _state = X1;
          _charOrIndex = byte & 0x1F;
          break;
        }
        final e = load8(at + i++) ^ 0x80;
        if (e >= 0x40) {
          reachabilityFence(bytes);
          _state = errorMissingExtension;
          _charOrIndex = i - 1;
          return "";
        }
        byte = (byte << 6) | e;
      }
      storeUint8(result, j++, byte);
    }
    reachabilityFence(bytes);
    return result;
  }

  /// Remembers the error [state] at [index], and gives no text.
  String _fail(int state, int index) {
    _state = state;
    _charOrIndex = index;
    return "";
  }

  /// Decodes into UTF-16 code units. Runs of ASCII go eight bytes at a time,
  /// and other whole valid sequences at once. Anything else goes through the
  /// states, from its first byte, as it would without these shortcuts.
  @patch
  String decode16(Uint8List bytes, int start, int end, int size) {
    final result = allocateTwoByteString(size);
    final at = dataAddress(bytes);
    var i = start, j = 0, state = _state, char = _charOrIndex;
    while (i < end) {
      final int byte;
      if (state == accept) {
        var first = load8(at + i);
        if (first < 0x80) {
          for (; i + 8 <= end; i += 8, j += 8) {
            final word = load64(at + i);
            if (word & _notAscii != 0) break;
            storeInt64(result, j * 2, _widen(word & 0xFFFFFFFF));
            storeInt64(result, j * 2 + 8, _widen(word >>> 32));
          }
          for (; i < end; i++) {
            first = load8(at + i);
            if (first >= 0x80) break;
            storeUint16(result, j++ * 2, first);
          }
          if (i == end) break;
        }
        var code = 0, length = 0;
        if (first >= 0xC2 && first < 0xE0) {
          if (i + 2 <= end) {
            final second = load8(at + i + 1);
            if (second & 0xC0 == 0x80) {
              code = (first & 0x1F) << 6 | second & 0x3F;
              length = 2;
            }
          }
        } else if (first >= 0xE0 && first < 0xF0) {
          if (i + 3 <= end) {
            final second = load8(at + i + 1), third = load8(at + i + 2);
            if ((second | third << 8) & 0xC0C0 == 0x8080) {
              code = (first & 0x0F) << 12 | (second & 0x3F) << 6 | third & 0x3F;
              // Not overlong, and not a surrogate.
              if (code >= 0x800 && code & 0xF800 != 0xD800) length = 3;
            }
          }
        } else if (first >= 0xF0) {
          code = _fourByteCode(at, i, end, first);
          if (code != 0) {
            j = _writeCode(result, j, code);
            i += 4;
            continue;
          }
        }
        if (length != 0) {
          storeUint16(result, j++ * 2, code);
          i += length;
          continue;
        }
        byte = first;
        i++;
        final type = loadUint8(typeTable, byte) & typeMask;
        char = byte & (shiftedByteMask >> type);
        state = loadUint8(transitionTable, type);
      } else {
        byte = load8(at + i++);
        final type = loadUint8(typeTable, byte) & typeMask;
        char = (byte & 0x3F) | (char << 6);
        state = loadUint8(transitionTable, state + type);
      }
      if (state == accept) {
        j = _writeCode(result, j, char);
      } else if (isErrorState(state)) {
        reachabilityFence(bytes);
        return _fail(state, i - 1);
      }
    }
    reachabilityFence(bytes);
    _state = state;
    _charOrIndex = char;
    return result;
  }
}

@patch
class Utf8Encoder {
  /// Measures the bytes first, so that they are written once, into a list of
  /// their length.
  @patch
  Uint8List convert(String string, [int start = 0, int? end]) {
    end = RangeError.checkValidRange(start, end, string.length);
    if (start == end) return Uint8List(0);
    final kind = classNumber(string);
    if (kind == ClassID.cidOneByteString) {
      return _encodeOneByte(string, start, end);
    }
    if (kind == ClassID.cidTwoByteString) {
      return _encodeTwoByte(string, start, end);
    }
    final encoder = _Utf8Encoder.withBufferSize((end - start) * 3);
    final endPosition = encoder._fillBuffer(string, start, end);
    if (endPosition != end) encoder._writeReplacementCharacter();
    return encoder._buffer.sublist(0, encoder._bufferIndex);
  }
}

/// The highest bit of each of four 16-bit code units and the next one: none is
/// set where all four are ASCII.
const _notAsciiUnits = 0xFF80FF80FF80FF80;

/// UTF-8 of the Latin-1 characters of [string] from [start] to [end].
Uint8List _encodeOneByte(String string, int start, int end) {
  var extra = 0, i = start;
  for (; i + 8 <= end; i += 8) {
    extra += _count(loadInt64(string, i) & _notAscii);
  }
  for (; i < end; i++) {
    extra += loadUint8(string, i) >> 7;
  }
  final result = Uint8List(end - start + extra);
  var j = 0;
  i = start;
  while (i < end) {
    for (; i + 8 <= end; i += 8, j += 8) {
      final word = loadInt64(string, i);
      if (word & _notAscii != 0) break;
      storeInt64(result, j, word);
    }
    if (i == end) break;
    final unit = loadUint8(string, i++);
    if (unit < 0x80) {
      storeUint8(result, j++, unit);
    } else {
      storeUint8(result, j++, 0xC0 | unit >> 6);
      storeUint8(result, j++, 0x80 | unit & 0x3F);
    }
  }
  return result;
}

/// The top bit of each of four 16-bit lanes.
const _laneTops = 0x8000800080008000;

/// The bits of four code units that are set from 0x800 on.
const _threeByteUnits = 0xF800F800F800F800;

/// Four first surrogates, as far as [_threeByteUnits] tells them.
const _surrogateUnits = 0xD800D800D800D800;

/// The top bit of each lane of [bits] that is not zero.
int _lanes(int bits) => (bits | (bits & ~_laneTops) + ~_laneTops) & _laneTops;

/// How many lanes of [tops], from [_lanes], are set.
int _countLanes(int tops) => (tops >>> 15) * 0x0001000100010001 >>> 48;

/// Whether none of the four code units of [units] is a surrogate.
bool _noSurrogate(int units) =>
    _lanes((units ^ _surrogateUnits) & _threeByteUnits) == _laneTops;

/// The three bytes of the code unit [unit], from 0x800 on, the first lowest.
int _threeBytes(int unit) =>
    0x8080E0 | unit >> 12 | (unit >> 6 & 0x3F) << 8 | (unit & 0x3F) << 16;

/// How many bytes the code units of [string] from [start] to [end] take.
int _measureTwoByte(String string, int start, int end) {
  var size = 0, i = start;
  while (i < end) {
    if (i + 4 <= end) {
      final units = loadInt64(string, i * 2);
      if (_noSurrogate(units)) {
        size +=
            4 +
            _countLanes(_lanes(units & _notAsciiUnits)) +
            _countLanes(_lanes(units & _threeByteUnits));
        i += 4;
        continue;
      }
    }
    final unit = loadUint16(string, i * 2);
    i++;
    // One byte, one more from 0x80 and another from 0x800.
    size += 1 + ((0x7F - unit) >>> 63) + ((0x7FF - unit) >>> 63);
    // A pair of surrogates takes four bytes: one more than the first.
    if (unit & 0xFC00 == 0xD800 &&
        i < end &&
        loadUint16(string, i * 2) & 0xFC00 == 0xDC00) {
      size += 1;
      i++;
    }
  }
  return size;
}

/// UTF-8 of the code units of [string] from [start] to [end]. A surrogate
/// without its pair is written as U+FFFD.
Uint8List _encodeTwoByte(String string, int start, int end) {
  final result = Uint8List(_measureTwoByte(string, start, end));
  var j = 0, i = start;
  while (i < end) {
    if (i + 4 <= end) {
      final units = loadInt64(string, i * 2);
      if (units & _notAsciiUnits == 0) {
        storeUint32(
          result,
          j,
          units & 0xFF |
              units >> 8 & 0xFF00 |
              units >> 16 & 0xFF0000 |
              units >>> 24 & 0xFF000000,
        );
        i += 4;
        j += 4;
        continue;
      }
      if (_lanes(units & _threeByteUnits) == _laneTops && _noSurrogate(units)) {
        final c = _threeBytes(units >> 32 & 0xFFFF);
        storeInt64(
          result,
          j,
          _threeBytes(units & 0xFFFF) |
              _threeBytes(units >> 16 & 0xFFFF) << 24 |
              c << 48,
        );
        storeUint32(result, j + 8, c >> 16 | _threeBytes(units >>> 48) << 8);
        i += 4;
        j += 12;
        continue;
      }
    }
    var unit = loadUint16(string, i * 2);
    i++;
    if (unit < 0x80) {
      storeUint8(result, j++, unit);
    } else if (unit < 0x800) {
      storeUint8(result, j++, 0xC0 | unit >> 6);
      storeUint8(result, j++, 0x80 | unit & 0x3F);
    } else {
      if (unit & 0xF800 == 0xD800) {
        final next = i < end ? loadUint16(string, i * 2) : 0;
        if (unit < 0xDC00 && next & 0xFC00 == 0xDC00) {
          final code = 0x10000 + ((unit & 0x3FF) << 10 | next & 0x3FF);
          storeUint8(result, j++, 0xF0 | code >> 18);
          storeUint8(result, j++, 0x80 | code >> 12 & 0x3F);
          storeUint8(result, j++, 0x80 | code >> 6 & 0x3F);
          storeUint8(result, j++, 0x80 | code & 0x3F);
          i++;
          continue;
        }
        unit = 0xFFFD;
      }
      storeUint8(result, j++, 0xE0 | unit >> 12);
      storeUint8(result, j++, 0x80 | unit >> 6 & 0x3F);
      storeUint8(result, j++, 0x80 | unit & 0x3F);
    }
  }
  return result;
}
