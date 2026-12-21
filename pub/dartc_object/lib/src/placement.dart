part of '../dartc_object.dart';

/// The instructions that x64 processors fetch together. A short loop that
/// crosses into a second line can take twice as long.
const codeLine = 64;

/// Byte offsets of the first instruction and of the end.
typedef CodeSpan = ({int start, int end});

/// The fewest bytes to skip from [at] to keep every loop within a line, or
/// zero if its loops never fit together.
int _skip(Fragment f, int at) {
  if (f.loops.isEmpty) return 0;
  for (var skip = 0; skip < codeLine; skip++) {
    if (f.loops.every(
      (l) =>
          (at + skip + l.start) ~/ codeLine ==
          (at + skip + l.end - 1) ~/ codeLine,
    )) {
      return skip;
    }
  }
  return 0;
}

/// Let functions change places so that padding is needed only when no
/// other function can fill the gap. One that continues into the next keeps
/// it there. With [anchored], the first one stays first.
void _placeLoops(
  Iterable<Fragment> functions,
  BytesBuilder text,
  void Function(Fragment) place, {
  required bool anchored,
}) {
  final waiting = <Fragment>[];
  var fixed = anchored;
  for (final f in functions) {
    if (!fixed && _skip(f, text.length) != 0) {
      waiting.add(f);
      continue;
    }
    place(f);
    fixed = f._continues;
    while (!fixed) {
      final i = waiting.indexWhere((w) => _skip(w, text.length) == 0);
      if (i < 0) break;
      final next = waiting.removeAt(i);
      place(next);
      fixed = next._continues;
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
    place(next);
  }
}
