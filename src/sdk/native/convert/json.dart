import 'dart:_compact_hash' show createMapFromValueRange;
import 'dart:_heap/layout.dart' show Objects;
import 'dart:_heap/machine.dart' show addressOf, classNumber;
import 'dart:_heap/machine.dart'
    as machine
    show load64, load8, outputBuffer, parseDouble, store8;
import 'dart:_heap/objects.dart'
    show
        dataAddress,
        lengthOf,
        loadInt64,
        loadReference,
        loadUint16,
        loadUint8,
        newCoreArray,
        storeInt64,
        storeReference,
        storeUint8;
import 'dart:_internal'
    show
        ClassID,
        allocateOneByteString,
        moveMemory,
        reachabilityFence,
        unsafeCast;

/// The longest number that the C parser takes, as `double.parse` has it.
const _longestNumber = 4000;

/// The address of the code units of the one-byte string [s].
int _unitsOf(String s) => addressOf(s) + Objects.elementsOffset;

/// The number in the [length] ASCII bytes at [address], which the JSON parser
/// checked, from the C parser that `double.parse` also ends in.
double _parseBytes(int address, int length) {
  final buffer = machine.outputBuffer();
  moveMemory(buffer, address, length);
  machine.store8(buffer + length, 0);
  return machine.parseDouble(buffer);
}

@patch
double _parseDouble(String source, int start, int end) {
  if (end - start > _longestNumber ||
      classNumber(source) != ClassID.cidOneByteString) {
    return double.parse(source.substring(start, end));
  }
  final result = _parseBytes(_unitsOf(source) + start, end - start);
  reachabilityFence(source);
  return result;
}

/// The class of a plain [Uint8List], whose bytes are one load each.
final int _plainBytes = classNumber(Uint8List(0));

@patch
class _JsonUtf8Parser {
  /// Takes a chunk as a plain [Uint8List], copying any other list of bytes or
  /// view, so that every byte is one load.
  @patch
  void parseChunk(List<int> value, int start, int end) {
    if (classNumber(value) == _plainBytes) {
      chunk = unsafeCast<Uint8List>(value);
    } else {
      chunk = Uint8List(end - start)..setRange(0, end - start, value, start);
      end -= start;
      start = 0;
    }
    chunkEnd = end;
    parse(start);
  }

  @patch
  int _getCharUnsafe(int position) => loadUint8(chunk, position);

  @patch
  double parseDouble(int start, int end) {
    final chunk = this.chunk;
    if (end - start > _longestNumber) {
      return double.parse(getString(start, end, 0x7f));
    }
    final result = _parseBytes(dataAddress(chunk) + start, end - start);
    reachabilityFence(chunk);
    return result;
  }

  /// Finds the end of an ASCII string eight bytes at a time. A string with
  /// other bytes, or one that goes on in the next chunk, takes the general
  /// path, which decodes them.
  int parseString(int position) {
    final chunk = this.chunk, end = chunkEnd, at = dataAddress(chunk);
    var i = position, char = -1;
    for (; i + 8 <= end; i += 8) {
      final word = machine.load64(at + i);
      final marks = _stringEnds(word) | word & _notAscii;
      if (marks != 0) {
        i += _before(marks);
        char = machine.load8(at + i);
        break;
      }
    }
    for (; char < 0 && i < end; i++) {
      final byte = machine.load8(at + i);
      if (byte == 0x22 || byte == 0x5C || byte < 0x20 || byte >= 0x80) {
        char = byte;
        i--;
      }
    }
    if (char < 0 || char >= 0x80) return super.parseString(position);
    if (char == 0x22) {
      final length = i - position;
      listener.handleString(
        _cached(length, listener)
            ? _key(at + position, length, position + 8 <= end)
            : _bytesAt(at + position, length),
      );
      reachabilityFence(chunk);
      return i + 1;
    }
    if (char == 0x5C) {
      beginString();
      if (position < i) addSliceToString(position, i);
      return parseStringToBuffer(i);
    }
    fail(i, "Control character in string");
  }

  @patch
  String getString(int start, int end, int bits) {
    final chunk = this.chunk;
    if (bits <= 0x7f) {
      final result = _bytesAt(dataAddress(chunk) + start, end - start);
      reachabilityFence(chunk);
      return result;
    }
    beginString();
    if (start < end) addSliceToString(start, end);
    return endString();
  }
}

/// Strings that decoding made, by [_keySlot]: object keys up to
/// [_longestCachedKey] bytes and all strings up to eight. Objects of the same
/// shape repeat their keys, which are then made, copied and hashed once.
final Object _keyCache = newCoreArray<Object>('_List', 512);

/// The first eight bytes of each string in [_keyCache], zero after its end,
/// so that one comparison tells a short one.
final Int64List _keyHeads = Int64List(512);

const _longestCachedKey = 32;

/// Whether a string of [length] bytes goes through [_keyCache].
bool _cached(int length, _JsonListener listener) =>
    length <= 8 || length <= _longestCachedKey && listener._keyNext;

/// The string of the [length] ASCII bytes at [address], from [_keyCache] if
/// it holds it. Eight bytes from [address] can be read when [whole].
String _key(int address, int length, bool whole) {
  var head = 0;
  if (whole) {
    head = machine.load64(address);
    if (length < 8) head &= (1 << (length * 8)) - 1;
  } else {
    for (var k = 0; k < length; k++) {
      head |= machine.load8(address + k) << (k * 8);
    }
  }
  final slot = ((head ^ length) * 0x9E3779B97F4A7C15) >>> 55;
  final cached = loadReference(_keyCache, slot);
  if (cached != null &&
      lengthOf(cached) == length &&
      loadInt64(_keyHeads, slot * 8) == head) {
    var k = 8;
    for (; k + 8 <= length; k += 8) {
      if (loadInt64(cached, k) != machine.load64(address + k)) break;
    }
    for (; k >= 8 && k < length; k++) {
      if (loadUint8(cached, k) != machine.load8(address + k)) break;
    }
    if (k >= length) return unsafeCast<String>(cached);
  }
  final key = _bytesAt(address, length);
  storeReference(_keyCache, slot, key);
  storeInt64(_keyHeads, slot * 8, head);
  return key;
}

/// A one-byte string of the [length] bytes at [address]. The caller keeps
/// their owner alive.
String _bytesAt(int address, int length) {
  final result = allocateOneByteString(length);
  if (length >= 64) {
    moveMemory(_unitsOf(result), address, length);
    reachabilityFence(result);
    return result;
  }
  var i = 0;
  for (; i + 8 <= length; i += 8) {
    storeInt64(result, i, machine.load64(address + i));
  }
  for (; i < length; i++) {
    storeUint8(result, i, machine.load8(address + i));
  }
  return result;
}

/// Each byte of a word set to 0x01, 0x20, '"' and '\'.
const _ones = 0x0101010101010101;
const _spaces = 0x2020202020202020;
const _quotes = 0x2222222222222222;
const _backslashes = 0x5C5C5C5C5C5C5C5C;

/// The high bit of each byte of [word] that ends a plain JSON string: '"', '\'
/// or a control character. Borrows can also set bits above the first such
/// byte, never below, so the lowest bit is exact.
int _stringEnds(int word) {
  final quote = word ^ _quotes, backslash = word ^ _backslashes;
  return ((quote - _ones) & ~quote |
          (backslash - _ones) & ~backslash |
          (word - _spaces) & ~word) &
      _notAscii;
}

/// Each 16-bit code unit of a word set to 1, space, '"' and '\'.
const _unitOnes = 0x0001000100010001;
const _unitSpaces = 0x0020002000200020;
const _unitQuotes = 0x0022002200220022;
const _unitBackslashes = 0x005C005C005C005C;

/// The high bit of each code unit of [word] that ends a plain JSON string,
/// exact for the lowest one, as [_stringEnds] is for bytes.
int _unitEnds(int word) {
  final quote = word ^ _unitQuotes, backslash = word ^ _unitBackslashes;
  return ((quote - _unitOnes) & ~quote |
          (backslash - _unitOnes) & ~backslash |
          (word - _unitSpaces) & ~word) &
      _laneTops;
}

/// How many bytes come before the first marked by the high bits of [marks].
int _before(int marks) => _count(((marks & -marks) - 1) & _notAscii);

@patch
class _JsonStringParser {
  /// Reads one-byte strings with a single load, without a call or a range
  /// check. The parser only asks for positions before [chunkEnd].
  @patch
  int _getCharUnsafe(int position) {
    final chunk = this.chunk;
    if (classNumber(chunk) == ClassID.cidOneByteString) {
      return loadUint8(chunk, position);
    }
    return chunk.codeUnitAt(position);
  }

  /// Finds the end of a string eight bytes at a time: eight one-byte or four
  /// two-byte code units.
  int parseString(int position) {
    final chunk = this.chunk, end = chunkEnd;
    final wide = classNumber(chunk) == ClassID.cidTwoByteString;
    var i = position;
    if (wide) {
      for (; i + 4 <= end; i += 4) {
        final marks = _unitEnds(loadInt64(chunk, i * 2));
        if (marks != 0) {
          i += _countLanes(((marks & -marks) - 1) & _laneTops);
          return _endString(position, i, loadUint16(chunk, i * 2));
        }
      }
    } else {
      for (; i + 8 <= end; i += 8) {
        final marks = _stringEnds(loadInt64(chunk, i));
        if (marks != 0) {
          i += _before(marks);
          return _endString(position, i, loadUint8(chunk, i));
        }
      }
    }
    for (; i < end; i++) {
      final char = chunk.codeUnitAt(i);
      if (char == 0x22 || char == 0x5C || char < 0x20) {
        return _endString(position, i, char);
      }
    }
    beginString();
    if (position < end) addSliceToString(position, end);
    return chunkString(_ChunkedJsonParser.STR_PLAIN);
  }

  /// Goes on after [char] at [at] ends the plain start of a string at [start],
  /// as the general path does.
  int _endString(int start, int at, int char) {
    if (char == 0x22) {
      final chunk = this.chunk, length = at - start;
      final String string;
      if (classNumber(chunk) != ClassID.cidOneByteString) {
        string = chunk.substring(start, at);
      } else {
        final address = _unitsOf(chunk) + start;
        string = _cached(length, listener)
            ? _key(address, length, start + 8 <= chunk.length)
            : _bytesAt(address, length);
        reachabilityFence(chunk);
      }
      listener.handleString(string);
      return at + 1;
    }
    if (char == 0x5C) {
      beginString();
      if (start < at) addSliceToString(start, at);
      return parseStringToBuffer(at);
    }
    fail(at, "Control character in string");
  }
}

@patch
class _JsonListener {
  /// The values of the open containers in order: the keys and values of
  /// objects and the elements of arrays. A raw array, written without the
  /// element checks of `List.add`.
  Object _values = newCoreArray<Object>('_List', 64);
  int _top = 0;

  /// The innermost open container: where its values start, shifted left by
  /// one, with the low bit set for an object. 0 at the top level.
  int _open = 0;

  /// [_open] of each container that the innermost is in.
  final List<int> _starts = [];

  /// Whether the next string is the key of an object: the innermost container
  /// is an object and has an even number of values.
  bool get _keyNext => _open & 1 != 0 && (_top - (_open >> 1)) & 1 == 0;

  void _begin(int kind) {
    _starts.add(_open);
    _open = _top << 1 | kind;
  }

  void _push(Object? value) {
    if (_top == lengthOf(_values)) _values = _copy(0, _top, _top * 2);
    storeReference(_values, _top++, value);
  }

  /// A raw array of [length] with the values from [start] to [end].
  Object _copy(int start, int end, int length) {
    final values = _values, result = newCoreArray<Object>('_List', length);
    for (var i = start; i < end; i++) {
      storeReference(result, i - start, loadReference(values, i));
    }
    return result;
  }

  @patch
  void beginObject() => _begin(1);

  @patch
  void propertyName() {
    _push(value);
    value = null;
  }

  @patch
  void propertyValue() {
    final reviver = this.reviver;
    _push(
      reviver == null
          ? value
          : reviver(loadReference(_values, _top - 1), value),
    );
    value = null;
  }

  @patch
  void endObject() {
    final start = _open >> 1;
    _open = _starts.removeLast();
    value = createMapFromValueRange<String, dynamic>(_values, start, _top);
    _top = start;
  }

  @patch
  void beginArray() => _begin(0);

  @patch
  void arrayElement() {
    final reviver = this.reviver;
    if (reviver != null) value = reviver(_top - (_open >> 1), value);
    _push(value);
    value = null;
  }

  @patch
  void endArray() {
    final start = _open >> 1;
    _open = _starts.removeLast();
    final values = _copy(start, _top, _top - start);
    value = List<dynamic>.of(unsafeCast<List<dynamic>>(values));
    _top = start;
  }
}
