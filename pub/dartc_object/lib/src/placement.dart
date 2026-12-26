part of '../dartc_object.dart';

/// The instructions that x64 processors fetch together. A short loop that
/// crosses into a second line can take twice as long.
const codeLine = 64;

/// Byte offsets of the first instruction and of the end.
typedef CodeSpan = (int start, int end);

/// Functions in the order they must run on, each continuing into the next.
final class _Chain(final List<Fragment> functions) {
  /// Bit `o` is set when every loop stays within a line if the chain starts at
  /// offset `o` within a line, and all bits if the loops never fit together.
  late final _fits = () {
    var fits = -1, offset = 0;
    for (final f in functions) {
      for (final (start, end) in f.loops) {
        final first = offset + start, last = offset + end - 1;
        for (var o = 0; o < codeLine; o++) {
          if ((o + first) ~/ codeLine != (o + last) ~/ codeLine) {
            fits &= ~(1 << o);
          }
        }
      }
      offset += f.code.length;
    }
    return fits == 0 ? -1 : fits;
  }();

  /// At how many offsets within a line every loop stays within one.
  late final _choices = () {
    var n = 0;
    for (var o = 0; o < codeLine; o++) {
      n += _fits >> o & 1;
    }
    return n;
  }();

  /// The fewest bytes to skip from [at] to keep every loop within a line.
  int skipFrom(int at) {
    var skip = 0;
    while (_fits >> (at + skip) % codeLine & 1 == 0) {
      skip++;
    }
    return skip;
  }
}

Iterable<_Chain> _chains(Iterable<Fragment> functions) sync* {
  var chain = <Fragment>[];
  for (final f in functions) {
    chain.add(f);
    if (f._continues) continue;
    yield _Chain(chain);
    chain = [];
  }
  if (chain.isNotEmpty) yield _Chain(chain);
}

/// Let functions change places so that padding is needed only when no
/// other function can fill the gap. Offsets in frame maps start from
/// [anchor], so everything up to it keeps its place. A function that
/// [shares] the bytes of one placed before it adds none.
///
/// The text takes the one of [_orders] that needs the fewest padding bytes.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required String? anchor,
  required Object? Function(Fragment) shares,
}) {
  final chains = _chains(functions).toList();
  _Plan? plan;
  for (final (:fill, :rarest) in _orders) {
    final next = _arrange(
      chains,
      text.length,
      anchor,
      shares,
      fill: fill,
      rarest: rarest,
    );
    if (plan == null || next.padding < plan.padding) plan = next;
    if (plan.padding == 0) break;
  }
  for (final (skip, chain) in plan!.steps) {
    // Nothing runs between functions. INT3 stops anything that would.
    if (skip != 0) text.add(Uint8List(skip)..fillRange(0, skip, 0xcc));
    chain.functions.forEach(place);
  }
}

/// Each order places a function as soon as its loops fit. With `fill`,
/// functions without loops or call maps, apart from the first, stay back to
/// fill a gap before a loop. Moving a call map would lengthen the frame table
/// between its neighbours. With `rarest`, the function that fits at the fewest
/// offsets goes first among those that fit.
const _orders = [
  (fill: false, rarest: false),
  (fill: true, rarest: false),
  (fill: false, rarest: true),
  (fill: true, rarest: true),
];

typedef _Plan = ({List<(int, _Chain)> steps, int padding});

/// The place in [waiting] of a chain whose loops fit at [at], or -1.
int _fitting(List<_Chain> waiting, int at, {required bool rarest}) {
  var best = -1;
  for (final (i, chain) in waiting.indexed) {
    if (chain.skipFrom(at) != 0) continue;
    if (!rarest) return i;
    if (best < 0 || chain._choices < waiting[best]._choices) best = i;
  }
  return best;
}

_Plan _arrange(
  List<_Chain> chains,
  int start,
  String? anchor,
  Object? Function(Fragment) shares, {
  required bool fill,
  required bool rarest,
}) {
  var at = start, padding = 0;
  final seen = <Object>{}, steps = <(int, _Chain)>[];
  int bytes(_Chain chain) {
    final keys = <Object>{};
    var n = 0;
    for (final f in chain.functions) {
      final key = shares(f);
      if (key == null || !seen.contains(key) && keys.add(key)) {
        n += f.code.length;
      }
    }
    return n;
  }

  void put(_Chain chain, [int skip = 0]) {
    final n = bytes(chain);
    for (final f in chain.functions) {
      if (shares(f) case final key?) seen.add(key);
    }
    padding += skip;
    at += skip + n;
    steps.add((skip, chain));
  }

  final waiting = <_Chain>[], fillers = <_Chain>[];
  var fixed = anchor != null;
  for (final chain in chains) {
    if (!fixed) {
      if (fill &&
          steps.isNotEmpty &&
          chain.functions.every(
            (f) => f.loops.isEmpty && f.safepoints.isEmpty,
          )) {
        fillers.add(chain);
        continue;
      }
      if (chain.skipFrom(at) != 0) {
        waiting.add(chain);
        continue;
      }
    }
    put(chain);
    fixed = fixed && chain.functions.every((f) => f.symbol != anchor);
    while (!fixed) {
      final i = _fitting(waiting, at, rarest: rarest);
      if (i < 0) break;
      put(waiting.removeAt(i));
    }
  }
  while (waiting.isNotEmpty) {
    var best = max(_fitting(waiting, at, rarest: rarest), 0);
    var skip = waiting[best].skipFrom(at);
    for (var i = 0; i < waiting.length && skip != 0; i++) {
      final next = waiting[i].skipFrom(at);
      if (next < skip) (best, skip) = (i, next);
    }
    if (skip != 0 && fillers.isNotEmpty) {
      // Only the line offset a filler ends at matters.
      final ends = waiting.fold(0, (all, w) => all | w._fits);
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
