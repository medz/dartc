part of 'core.dart';

/// The end of all characters.
const _allCharacters = 0x110000;

/// Bits for the first 256 characters, and the bounds only for larger ones.
final class _CharSet(List<int> bounds) {
  final _high = bounds.isEmpty || bounds.last <= 0x100 ? const <int>[] : bounds;
  final Bytes _low = Bytes(32);

  this {
    for (var i = 0; i < bounds.length && bounds[i] < 0x100; i += 2) {
      final end = min(bounds[i + 1], 0x100);
      for (var low = bounds[i]; low < end;) {
        final at = low >>> 6 << 3, high = min(end, (low | 63) + 1);
        final bits = (-1 >>> (64 - (high - low))) << (low & 63);
        _low.set64(at, _low.getInt64(at) | bits);
        low = high;
      }
    }
  }

  bool has(int code) => code < 0x100 ? hasLow(code) : _isInBounds(_high, code);

  bool hasLow(int code) =>
      _low.getInt64(code >>> 6 << 3) >>> (code & 63) & 1 != 0;
}

/// Whether an odd number of [bounds] is not above [code].
bool _isInBounds(List<int> bounds, int code) {
  var low = 0, high = bounds.length;
  while (low < high) {
    final middle = low + high >> 1;
    if (bounds[middle] <= code) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low.isOdd;
}

/// The bounds of all characters in [ranges], which are pairs of bounds in any
/// order.
List<int> _unionOf(List<int> ranges) {
  if (ranges.length <= 2) return ranges;
  // An end has 21 bits, so that the order is that of the starts.
  final packed = [
    for (var i = 0; i < ranges.length; i += 2) ranges[i] << 21 | ranges[i + 1],
  ]..sort();
  final result = <int>[];
  for (final range in packed) {
    final start = range >> 21, end = range & 0x1fffff;
    if (result.isEmpty || start > result.last) {
      result
        ..add(start)
        ..add(end);
    } else if (end > result.last) {
      result.last = end;
    }
  }
  return result;
}

List<int> _complementOf(List<int> bounds) {
  final startsAll = bounds.isNotEmpty && bounds.first == 0;
  final endsAll = bounds.isNotEmpty && bounds.last == _allCharacters;
  return [
    if (!startsAll) 0,
    ...bounds.getRange(
      startsAll ? 1 : 0,
      endsAll ? bounds.length - 1 : bounds.length,
    ),
    if (!endsAll) _allCharacters,
  ];
}

const _digitBounds = [0x30, 0x3a];
const _wordBounds = [0x30, 0x3a, 0x41, 0x5b, 0x5f, 0x60, 0x61, 0x7b];

/// With the letters that are s and k without their case.
const _wordBoundsWithoutCase = [..._wordBounds, 0x17f, 0x180, 0x212a, 0x212b];
const _spaceBounds = [
  ...[0x9, 0xe, 0x20, 0x21, 0xa0, 0xa1, 0x1680, 0x1681, 0x2000, 0x200b],
  ...[0x2028, 0x202a, 0x202f, 0x2030, 0x205f, 0x2060, 0x3000, 0x3001],
  ...[0xfeff, 0xff00],
];
const _lineEndBounds = [0xa, 0xb, 0xd, 0xe, 0x2028, 0x202a];

/// What Canonicalize of ECMAScript gives for [code].
int _canonical(int code, bool isUnicode) {
  if (isUnicode) {
    // The lower case of this letter is that of I, but it is not the same.
    if (code == 0x130) return code;
    final other = _mappedCode(code, _foldRanges);
    return other == code ? _mappedCode(code, _lowerRanges) : other;
  }
  final upper = _mappedCode(code, _upperRanges);
  // An ASCII letter is only the same as another one. The whole upper case of
  // what has a title case letter here is two letters.
  final isTitle =
      upper >= 0x1f88 && upper < 0x1fb0 && upper & 8 != 0 ||
      upper == 0x1fbc ||
      upper == 0x1fcc ||
      upper == 0x1ffc;
  return isTitle || upper < 0x80 && code >= 0x80 ? code : upper;
}

/// The letters with others that are the same without their case, in groups.
final _alikeUnicode = _groupsOfAlike(true);
final _alikeUnits = _groupsOfAlike(false);

List<List<int>> _groupsOfAlike(bool isUnicode) {
  final groups = <int, List<int>>{};
  void add(int code) {
    final same = _canonical(code, isUnicode);
    if (same == code) return;
    final group = groups[same] ??= [same];
    if (!group.contains(code)) group.add(code);
  }

  for (final ranges
      in isUnicode ? [_lowerRanges, _foldRanges] : [_upperRanges]) {
    for (final range in ranges) {
      final first = range >> 40, step = 1 + (range >> 22 & 1);
      final count = range >> 23 & 0xffff;
      for (var i = 0; i < count; i++) {
        add(first + i * step);
      }
    }
  }
  return [...groups.values];
}

/// The characters that are the same as one of [bounds] without their case.
List<int> _withoutCase(List<int> bounds, bool isUnicode) {
  List<int>? result;
  void add(int code) => (result ??= [...bounds])
    ..add(code)
    ..add(code + 1);
  if (bounds.isEmpty || bounds.last <= 0x80) {
    for (var i = 0; i < bounds.length; i += 2) {
      for (var code = bounds[i]; code < bounds[i + 1]; code++) {
        final letter = code | 0x20;
        if (letter < 0x61 || letter > 0x7a) continue;
        add(code ^ 0x20);
        if (isUnicode && letter == 0x73) add(0x17f);
        if (isUnicode && letter == 0x6b) add(0x212a);
      }
    }
  } else {
    for (final group in isUnicode ? _alikeUnicode : _alikeUnits) {
      if (group.any((code) => _isInBounds(bounds, code))) {
        for (final code in group) {
          add(code);
        }
      }
    }
  }
  return result == null ? bounds : _unionOf(result!);
}
