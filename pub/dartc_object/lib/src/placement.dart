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

/// Bit `o` is set when every loop of [chain] stays within a line if the
/// chain starts at offset `o` within a line.
int _fitting(_Chain chain) {
  final loops = <CodeSpan>[];
  var offset = 0;
  for (final f in chain) {
    for (final (:start, :end) in f.loops) {
      loops.add((start: offset + start, end: offset + end - 1));
    }
    offset += f.code.length;
  }
  var mask = 0;
  for (var o = 0; o < codeLine; o++) {
    if (loops.every(
      (l) => (o + l.start) ~/ codeLine == (o + l.end) ~/ codeLine,
    )) {
      mask |= 1 << o;
    }
  }
  return mask;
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
/// [anchor], so everything up to it keeps its place. A function that
/// [shares] the bytes of one placed before it adds none.
///
/// Two orders are worked out. One places each function as soon as its
/// loops fit. The other keeps functions without loops or call maps, apart
/// from the first, back to fill a gap before a loop. Moving a call map
/// would lengthen the frame table between its neighbours. The text takes
/// the order that needs fewer padding bytes.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required String? anchor,
  required Object? Function(Fragment) shares,
}) {
  final chains = _chains(functions).toList();
  final eager = _arrange(chains, text.length, anchor, shares, fill: false);
  // Without padding there is no gap to fill.
  final filled = eager.padding == 0
      ? eager
      : _arrange(chains, text.length, anchor, shares, fill: true);
  final plan = filled.padding < eager.padding ? filled : eager;
  for (final (skip, chain) in plan.steps) {
    // Nothing runs between functions. INT3 stops anything that would.
    if (skip != 0) text.add(Uint8List(skip)..fillRange(0, skip, 0xcc));
    chain.forEach(place);
  }
}

typedef _Plan = ({List<(int, _Chain)> steps, int padding});

_Plan _arrange(
  List<_Chain> chains,
  int start,
  String? anchor,
  Object? Function(Fragment) shares, {
  required bool fill,
}) {
  var at = start, padding = 0;
  final seen = <Object>{}, steps = <(int, _Chain)>[];
  int bytes(_Chain chain) {
    final keys = <Object>{};
    var n = 0;
    for (final f in chain) {
      final key = shares(f);
      if (key == null || !seen.contains(key) && keys.add(key)) {
        n += f.code.length;
      }
    }
    return n;
  }

  void put(_Chain chain, [int skip = 0]) {
    final n = bytes(chain);
    for (final f in chain) {
      if (shares(f) case final key?) seen.add(key);
    }
    padding += skip;
    at += skip + n;
    steps.add((skip, chain));
  }

  final waiting = <_Chain>[], fillers = <_Chain>[], fits = <_Chain, int>{};
  var fixed = anchor != null;
  for (final chain in chains) {
    if (!fixed) {
      if (fill &&
          steps.isNotEmpty &&
          chain.every((f) => f.loops.isEmpty && f.safepoints.isEmpty)) {
        fillers.add(chain);
        continue;
      }
      if (_skip(chain, at) != 0) {
        waiting.add(chain);
        continue;
      }
    }
    put(chain);
    fixed = fixed && chain.every((f) => f.symbol != anchor);
    while (!fixed) {
      final i = waiting.indexWhere((w) => _skip(w, at) == 0);
      if (i < 0) break;
      put(waiting.removeAt(i));
    }
  }
  while (waiting.isNotEmpty) {
    var best = 0;
    var skip = _skip(waiting[0], at);
    for (var i = 1; i < waiting.length && skip != 0; i++) {
      final next = _skip(waiting[i], at);
      if (next < skip) (best, skip) = (i, next);
    }
    if (skip != 0 && fillers.isNotEmpty) {
      // Only the line offset a filler ends at matters.
      var ends = 0;
      for (final w in waiting) {
        ends |= fits[w] ??= _fitting(w);
      }
      final gap = fillers.indexWhere(
        (f) => ends >> ((at + bytes(f)) % codeLine) & 1 != 0,
      );
      if (gap >= 0) {
        put(fillers.removeAt(gap));
        continue;
      }
    }
    put(waiting.removeAt(best), skip);
  }
  fillers.forEach(put);
  return (steps: steps, padding: padding);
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
