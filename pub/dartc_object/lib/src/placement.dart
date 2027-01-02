part of '../dartc_object.dart';

/// The instructions that x64 processors fetch together. A short loop that
/// crosses into a second line can take twice as long.
const codeLine = 64;

/// Byte offsets of the first instruction and of the end.
typedef CodeSpan = (int start, int end);

/// Functions in the order they must run on, each continuing into the next.
final class _Chain(final int _place) {
  final functions = <Fragment>[];

  /// The one behind this that waits for the same offsets or fills as much, and
  /// in the first of them the last.
  _Chain? _next;
  late _Chain _last;

  late final _isMapped = functions.any((f) => f.safepoints.isNotEmpty);

  /// Bit `o` is set when every loop stays within a line if the chain starts at
  /// offset `o` within a line, and all bits if the loops never fit together.
  late final _fits = () {
    var fits = -1, offset = 0;
    for (final f in functions) {
      for (final (start, end) in f.loops) {
        final bytes = end - start;
        if (bytes > codeLine) return -1;
        // It crosses into the next line from each of the last offsets.
        final crosses = (1 << bytes - 1) - 1 << codeLine + 1 - bytes;
        fits &= ~_turned(crosses, offset + start);
      }
      offset += f.code.length;
    }
    return fits == 0 ? -1 : fits;
  }();

  /// How many line offsets are in [_fits].
  late final _choices = () {
    var count = 0;
    for (var rest = _fits; rest != 0; rest &= rest - 1) {
      count++;
    }
    return count;
  }();

  /// The fewest bytes to skip from [at] to keep every loop within a line.
  int skipFrom(int at) => _skip(_fits, at);

  /// The bytes from [at] to the first of the line offsets in [fits].
  static int _skip(int fits, int at) {
    final from = _turned(fits, at);
    return (~from & from - 1).bitLength;
  }

  /// The line offsets that [by] bytes more bring to those in [offsets].
  static int _turned(int offsets, int by) {
    final least = by % codeLine;
    return offsets >>> least | offsets << codeLine - least;
  }
}

List<_Chain> _chains(Iterable<Fragment> functions) {
  final chains = <_Chain>[];
  _Chain? open;
  for (final f in functions) {
    if (open == null) chains.add(open = _Chain(chains.length));
    open.functions.add(f);
    if (!f._continues) open = null;
  }
  return chains;
}

/// Let functions change places so that padding is needed only when no
/// other function can fill the gap. Offsets in frame maps start from
/// [anchor], so everything up to it keeps its place. A function that
/// [shares] the bytes of one placed before it adds none.
///
/// Orders are worked out until one needs no padding, or hardly any in both ways
/// below, or the text takes the one that needs the least. Each places a function as soon as its loops fit.
/// Every other one keeps functions without loops or call maps, apart from the
/// first, back to fill a gap before a loop. Code between two call maps lengthens
/// the frame table, so the functions without any go behind the others.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required String? anchor,
  required Object? Function(Fragment) shares,
}) {
  final all = _chains(functions);
  final fixed = all.indexWhere(
    (chain) => chain.functions.any((f) => f.symbol == anchor),
  );
  final chains = [
    ...all.take(fixed + 1),
    for (final mapped in [true, false])
      ...all.skip(fixed + 1).where((chain) => chain._isMapped == mapped),
  ];
  _Plan? plan;
  for (var order = 0; order < 32; order++) {
    final most = plan?.padding ?? 1 << 62;
    final next = _Plan(shares, text.length, order >> 1, most)
      ..arrange(chains, anchor, fill: order & 1 != 0);
    if (!next._fails) plan = next;
    final least = plan!.padding;
    if (least == 0 || order.isOdd && least < chains.length) break;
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
  var int _at,
  final int _variant,

  /// The padding that this one has to stay below.
  final int _most,
) {
  final chains = <_Chain>[], skips = <int>[];
  final _seen = <Object>{};

  /// The first of those that wait for each set of offsets.
  final _waiting = <_Chain>[];
  final _fillers = <_Chain>[], _filled = <_Chain>{};

  /// The first of the fillers that end at each line offset if they start at the
  /// first one. To find one takes the same time however many there are.
  final _ending = List<_Chain?>.filled(codeLine, null);
  var padding = 0;

  /// Whether this is no better, and then it is not worked out to the end.
  bool get _fails => padding >= _most;

  /// The bytes that [chain] adds, which are [_seen] from now on, or only in the
  /// set [added] if it is given.
  int _bytes(_Chain chain, [Set<Object>? added]) {
    var n = 0;
    for (final f in chain.functions) {
      final key = _shares(f);
      if (key == null ||
          !(added != null && _seen.contains(key)) &&
              (added ?? _seen).add(key)) {
        n += f.code.length;
      }
    }
    return n;
  }

  void _put(_Chain chain, int skip) {
    padding += skip;
    _at += skip + _bytes(chain);
    chains.add(chain);
    skips.add(skip);
  }

  void arrange(List<_Chain> all, String? anchor, {required bool fill}) {
    var fixed = anchor != null;
    for (final chain in all) {
      if (_fails) return;
      if (!fixed) {
        if (fill &&
            chains.isNotEmpty &&
            chain.functions.every(
              (f) => f.loops.isEmpty && f.safepoints.isEmpty,
            )) {
          _fillers.add(chain);
          final size = _bytes(chain, {}) % codeLine;
          _ending[size] = _behind(_ending[size], chain);
          continue;
        }
        if (chain.skipFrom(_at) != 0) {
          _wait(chain);
          continue;
        }
      }
      _put(chain, 0);
      fixed = fixed && chain.functions.every((f) => f.symbol != anchor);
      if (!fixed) _drain(all: false);
    }
    _drain(all: true);
    for (final chain in _fillers) {
      if (!_filled.contains(chain)) _put(chain, 0);
    }
  }

  /// The first of those that [chain] now is the last of.
  _Chain _behind(_Chain? first, _Chain chain) {
    chain
      .._next = null
      .._last = chain;
    if (first == null) return chain;
    first._last = first._last._next = chain;
    return first;
  }

  void _wait(_Chain chain) {
    for (final first in _waiting) {
      if (first._fits == chain._fits) {
        _behind(first, chain);
        return;
      }
    }
    _waiting.add(_behind(null, chain));
  }

  /// Places the waiting functions that fit, or [all] of them.
  void _drain({required bool all}) {
    while (_waiting.isNotEmpty && !_fails) {
      var chain = _waiting[0];
      for (final other in _waiting) {
        if (_rank(other) < _rank(chain)) chain = other;
      }
      final skip = chain.skipFrom(_at);
      if (skip != 0) {
        if (!all) return;
        if (_filler(skip) case final filler?) {
          _filled.add(filler);
          _put(filler, 0);
          continue;
        }
      }
      _waiting.remove(chain);
      if (_after(chain) case final next?) _waiting.add(next);
      _put(chain, skip);
    }
  }

  /// The first of those behind [chain].
  static _Chain? _after(_Chain chain) => chain._next?.._last = chain._last;

  /// Lower for what goes first here. Of the functions that skip the same, that
  /// is one that fits in the fewest places. Each further variant prefers others,
  /// as the remainder of a prime spreads them. The first one goes first among
  /// equals.
  int _rank(_Chain chain) {
    final among = _variant == 0 ? chain._choices : chain._fits * _variant % 67;
    return chain.skipFrom(_at) * 2 * codeLine + among << 32 | chain._place;
  }

  /// The first filler that ends nearest to where a waiting function fits, if
  /// that takes fewer bytes than [skip] from there. It leaves [_ending].
  _Chain? _filler(int skip) {
    if (_fillers.length == _filled.length) return null;
    // Only the line offset a filler ends at matters.
    var ends = 0;
    for (final chain in _waiting) {
      ends |= chain._fits;
    }
    var found = -1, least = skip;
    for (var size = 0; size < codeLine; size++) {
      var first = _ending[size];
      if (first == null) continue;
      final rest = _Chain._skip(ends, _at + size);
      if (rest > least || rest == least && found < 0) continue;
      // One whose bytes are there by now fills nothing.
      while (first != null && _bytes(first, {}) == 0) {
        first = _after(first);
      }
      _ending[size] = first;
      if (first != null &&
          (rest < least || first._place < _ending[found]!._place)) {
        (found, least) = (size, rest);
      }
    }
    if (found < 0) return null;
    final filler = _ending[found]!;
    _ending[found] = _after(filler);
    return filler;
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
