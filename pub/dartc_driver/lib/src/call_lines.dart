part of '../dartc_driver.dart';

/// A function with the line of a call in it, for a stack trace.
typedef _TracedFrame = (String name, int line);

/// The lines of the calls of a text, for stack traces.
final class _CallLines(
  Iterable<CallLine> calls,
  int first,
  Map<Declaration, String> declared,
) {
  /// Each call with its key, which is how far the byte before the address that
  /// it returns to lies behind the first function, and with its frames from the
  /// outermost on. That one is the function with the address, which the table
  /// of names knows, so it has no name here.
  final _calls = <(int, List<_TracedFrame>)>[];

  this {
    for (final call in calls) {
      final frames = <_TracedFrame>[];
      var line = call.line as SourceLine;
      for (; line.within != null; line = line.within!) {
        // A function that a trace leaves out has no name, and one that only
        // hands on has a line below zero.
        final name = declared[line.function] ?? '';
        if (name.isNotEmpty && line.line >= 0) frames.add((name, line.line));
      }
      if (line.line == 0 && frames.isEmpty) continue;
      frames.add(('', line.line));
      _calls.add((call.offset - 1 - first, frames.reversed.toList()));
    }
    _calls.sort((a, b) => a.$1.compareTo(b.$1));
  }

  bool get isEmpty => _calls.isEmpty;

  /// The names of the functions that are part of others, each once.
  Set<String> get names => {
    for (final (_, frames) in _calls)
      for (final (name, _) in frames.skip(1)) name,
  };

  /// The calls, where [places] gives the bit at which each of the [names]
  /// starts in the table of names.
  ///
  /// A word tells how many calls there are, and then two for each block of 32
  /// calls the key of its first one and at which byte the block starts, from the
  /// start of this.
  ///
  /// Each call is numbers in groups of seven bits, the low ones first: how far
  /// its key is from the one before, and then how its frames differ from those
  /// of the call before, which in the first call of a block are the outermost
  /// one with line 0. This is twice the change of a line, which has its sign in
  /// the lowest bit, and one more if frames leave or come. Then it has how many
  /// leave and how many come. The line that changes is that of the innermost of
  /// those that stay. Each that comes has the place of its name and its line. A
  /// line of 0 is not known.
  Uint8List encode(Map<String, int> places) {
    final bytes = BytesBuilder(copy: false);
    void number(int number) {
      for (; number > 0x7f; number >>>= 7) {
        bytes.addByte(number & 0x7f | 0x80);
      }
      bytes.addByte(number);
    }

    final header = Int32List(1 + 2 * ((_calls.length + 31) >> 5));
    header[0] = _calls.length;
    var key = 0, before = const <_TracedFrame>[];
    for (final (i, (at, frames)) in _calls.indexed) {
      if (i & 31 == 0) {
        header[1 + (i >> 4)] = key = at;
        header[2 + (i >> 4)] = header.lengthInBytes + bytes.length;
        before = const [('', 0)];
      }
      number(at - key);
      key = at;
      var kept = 1;
      while (kept < before.length &&
          kept < frames.length &&
          before[kept - 1] == frames[kept - 1] &&
          before[kept].$1 == frames[kept].$1) {
        kept++;
      }
      final change = frames[kept - 1].$2 - before[kept - 1].$2;
      final moved = kept < before.length || kept < frames.length;
      number((change << 1 ^ change >> 63) << 1 | (moved ? 1 : 0));
      if (moved) {
        number(before.length - kept);
        number(frames.length - kept);
        for (final (name, line) in frames.skip(kept)) {
          number(places[name]!);
          number(line);
        }
      }
      before = frames;
    }
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(bytes.takeBytes()))
        .takeBytes();
  }
}
