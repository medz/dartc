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
/// Four orders are worked out, and the text takes the one that needs the
/// fewest padding bytes. Each places a function as soon as its loops fit.
/// With `fill`, functions without loops or call maps, apart from the first,
/// stay back to fill a gap before a loop. Moving a call map would lengthen the
/// frame table between its neighbours. With `rarest`, the function that fits
/// at the fewest offsets goes first among those that fit.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required String? anchor,
  required Object? Function(Fragment) shares,
}) {
  final chains = _chains(functions).toList();
  _Plan? plan;
  for (var order = 0; order < 4; order++) {
    final next = _Plan(shares, text.length, rarest: order & 2 != 0)
      ..arrange(chains, anchor, fill: order & 1 != 0);
    if (plan == null || next.padding < plan.padding) plan = next;
    if (plan.padding == 0) break;
  }
  for (final (i, chain) in plan!.chains.indexed) {
    // Nothing runs between functions. INT3 stops anything that would.
    final skip = plan.skips[i];
    if (skip != 0) text.add(Uint8List(skip)..fillRange(0, skip, 0xcc));
    chain.functions.forEach(place);
  }
}

/// Functions in the order they get, and the padding before each.
final class _Plan(
  final Object? Function(Fragment) _shares,
  var int _at, {
  required final bool rarest,
}) {
  final chains = <_Chain>[], skips = <int>[];
  final _seen = <Object>{};
  final _waiting = <_Chain>[], _fillers = <_Chain>[];
  var padding = 0;

  int _bytes(_Chain chain) {
    final keys = <Object>{};
    var n = 0;
    for (final f in chain.functions) {
      final key = _shares(f);
      if (key == null || !_seen.contains(key) && keys.add(key)) {
        n += f.code.length;
      }
    }
    return n;
  }

  void _put(_Chain chain, int skip) {
    padding += skip;
    _at += skip + _bytes(chain);
    for (final f in chain.functions) {
      if (_shares(f) case final key?) _seen.add(key);
    }
    chains.add(chain);
    skips.add(skip);
  }

  void arrange(List<_Chain> all, String? anchor, {required bool fill}) {
    var fixed = anchor != null;
    for (final chain in all) {
      if (!fixed) {
        if (fill &&
            chains.isNotEmpty &&
            chain.functions.every(
              (f) => f.loops.isEmpty && f.safepoints.isEmpty,
            )) {
          _fillers.add(chain);
          continue;
        }
        if (chain.skipFrom(_at) != 0) {
          _waiting.add(chain);
          continue;
        }
      }
      _put(chain, 0);
      fixed = fixed && chain.functions.every((f) => f.symbol != anchor);
      if (!fixed) _drain(all: false);
    }
    _drain(all: true);
    for (final chain in _fillers) {
      _put(chain, 0);
    }
  }

  /// Places the waiting functions that fit, or [all] of them.
  void _drain({required bool all}) {
    while (_waiting.isNotEmpty) {
      var best = 0;
      for (var i = 1; i < _waiting.length; i++) {
        if (_rank(_waiting[i]) < _rank(_waiting[best])) best = i;
      }
      final skip = _waiting[best].skipFrom(_at);
      if (skip != 0) {
        if (!all) return;
        final gap = _filler();
        if (gap >= 0) {
          _put(_fillers.removeAt(gap), 0);
          continue;
        }
      }
      _put(_waiting.removeAt(best), skip);
    }
  }

  /// Lower for what goes first here: what skips less, then the [rarest].
  int _rank(_Chain chain) =>
      chain.skipFrom(_at) * 2 * codeLine + (rarest ? chain._choices : 0);

  /// The place of a filler that ends where a waiting function fits, or -1.
  int _filler() {
    // Only the line offset a filler ends at matters.
    var ends = 0;
    for (final chain in _waiting) {
      ends |= chain._fits;
    }
    for (var i = 0; i < _fillers.length; i++) {
      if (ends >> (_at + _bytes(_fillers[i])) % codeLine & 1 != 0) return i;
    }
    return -1;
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
