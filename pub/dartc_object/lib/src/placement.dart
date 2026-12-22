part of '../dartc_object.dart';

/// The instructions that x64 processors fetch together. A short loop that
/// crosses into a second line can take twice as long.
const codeLine = 64;

/// Byte offsets of the first instruction and of the end.
typedef CodeSpan = ({int start, int end});

/// Functions in the order they must run on, each continuing into the next.
typedef _Chain = List<Fragment>;

/// The fewest bytes to skip from [at] to keep every loop within a line, or
/// zero if its loops never fit together.
int _skip(_Chain chain, int at) {
  final loops = <CodeSpan>[];
  for (final f in chain) {
    for (final (:start, :end) in f.loops) {
      loops.add((start: at + start, end: at + end - 1));
    }
    at += f.code.length;
  }
  if (loops.isEmpty) return 0;
  for (var skip = 0; skip < codeLine; skip++) {
    if (loops.every(
      (l) => (skip + l.start) ~/ codeLine == (skip + l.end) ~/ codeLine,
    )) {
      return skip;
    }
  }
  return 0;
}

Iterable<_Chain> _chains(Iterable<Fragment> functions) sync* {
  var chain = <Fragment>[];
  for (final f in functions) {
    chain.add(f);
    if (f._continues) continue;
    yield chain;
    chain = [];
  }
  if (chain.isNotEmpty) yield chain;
}

/// Let functions change places so that padding is needed only when no
/// other function can fill the gap. Offsets in frame maps start from
/// [anchor], so everything up to it keeps its place.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required String? anchor,
}) {
  final waiting = <_Chain>[];
  var fixed = anchor != null;
  for (final chain in _chains(functions)) {
    if (!fixed && _skip(chain, text.length) != 0) {
      waiting.add(chain);
      continue;
    }
    chain.forEach(place);
    fixed = fixed && chain.every((f) => f.symbol != anchor);
    while (!fixed) {
      final i = waiting.indexWhere((w) => _skip(w, text.length) == 0);
      if (i < 0) break;
      waiting.removeAt(i).forEach(place);
    }
  }
  while (waiting.isNotEmpty) {
    var best = 0;
    for (var i = 1; i < waiting.length; i++) {
      if (_skip(waiting[i], text.length) < _skip(waiting[best], text.length)) {
        best = i;
      }
    }
    final next = waiting.removeAt(best), skip = _skip(next, text.length);
    // Nothing runs between functions. INT3 stops anything that would.
    text.add(Uint8List(skip)..fillRange(0, skip, 0xcc));
    next.forEach(place);
  }
}

/// The boundary that x64 compilers align functions to.
const x64Block = 16;

/// Orders whole, independently callable x64 functions before they get PCs. A
/// neighbor of a different size can fill a partial block exactly. The end of
/// the pair stays at the same address in either order.
void packX64Functions(List<Fragment> functions) {
  var offset = 0;
  for (var i = 0; i + 1 < functions.length; i++) {
    final first = functions[i], second = functions[i + 1];
    final size = first.code.length;
    final remaining = -offset % x64Block;
    if (remaining != 0 &&
        second.code.length == remaining &&
        size != remaining &&
        size > 0 &&
        size <= x64Block) {
      functions[i] = second;
      functions[i + 1] = first;
    }
    offset += functions[i].code.length;
  }
}

/// Favors short ARM64 entries within a 32-byte fetch block. A longer body can
/// trade places if both lengths have the same remainder. Intervening functions
/// move by whole blocks for any section address. The split is an estimate
/// relative to the start of text. Requiring the C linker to align that start
/// can add padding to the final program.
void packArm64Functions(List<Fragment> functions) {
  const block = 32;
  final split = <int, int>{};
  var offset = 0;
  for (final (i, f) in functions.indexed) {
    final bytes = f.code.length;
    final part = bytes % block;
    if (offset % block + part > block) {
      if (bytes < block) split.putIfAbsent(bytes, () => i);
    } else if (bytes > block) {
      final earlier = split.remove(part);
      if (earlier != null) {
        functions[i] = functions[earlier];
        functions[earlier] = f;
      }
    }
    offset += bytes;
  }
}
