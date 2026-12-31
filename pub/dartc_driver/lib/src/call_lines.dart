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

  /// The names of the functions that are part of others, each once, the one
  /// that comes most often first, so that its place is a small number.
  List<String> get names {
    final uses = <String, int>{};
    for (final (_, frames) in _calls) {
      for (final (name, _) in frames.skip(1)) {
        uses[name] = (uses[name] ?? 0) + 1;
      }
    }
    final names = uses.keys.toList();
    final order = List.generate(names.length, (i) => i)
      ..sort((a, b) {
        final more = uses[names[b]]!.compareTo(uses[names[a]]!);
        return more != 0 ? more : a - b;
      });
    return [for (final i in order) names[i]];
  }

  /// The calls, where the codes of the [names] start at the bit [first] of the
  /// table of names, and [places] gives how many codes come before each name.
  ///
  /// Words tell how many calls there are and that bit, and then two for each
  /// block of 32 calls the key of its first one and at which bit the block
  /// starts, from the start of this.
  ///
  /// Each call is numbers, each in as few bits as it needs. A number has the
  /// lowest bits that its kind has as they are, and before them the rest, plus
  /// one, as the Elias gamma code writes it: as many zeros as it has bits below
  /// its highest one, a one, and those bits.
  ///
  /// A call has how far its key is from the one before, with five bits as they
  /// are, and then how its frames differ from those of the call before, which
  /// in the first call of a block are the outermost one with line 0. This is,
  /// with one bit, twice the change of a line, which has its sign in the lowest
  /// bit, and one more if frames leave or come. Then it has, with one bit each,
  /// how many leave and how many come. The line that changes is that of the
  /// innermost of those that stay. Each that comes has the place of its name,
  /// with eleven bits, and its line, with six. A line of 0 is not known.
  Uint8List encode(Map<String, int> places, int first) {
    final bits = _Bits();
    void number(int number, int low) {
      final high = (number >> low) + 1, length = high.bitLength - 1;
      bits
        ..add(1 << length, length + 1)
        ..add(high - (1 << length), length)
        ..add(number & (1 << low) - 1, low);
    }

    final header = Int32List(2 + 2 * ((_calls.length + 31) >> 5));
    header[0] = _calls.length;
    header[1] = first;
    var key = 0, before = const <_TracedFrame>[];
    for (final (i, (at, frames)) in _calls.indexed) {
      if (i & 31 == 0) {
        header[2 + (i >> 4)] = key = at;
        header[3 + (i >> 4)] = 8 * header.lengthInBytes + bits.length;
        before = const [('', 0)];
      }
      number(at - key, 5);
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
      number((change << 1 ^ change >> 63) << 1 | (moved ? 1 : 0), 1);
      if (moved) {
        number(before.length - kept, 1);
        number(frames.length - kept, 1);
        for (final (name, line) in frames.skip(kept)) {
          number(places[name]!, 11);
          number(line, 6);
        }
      }
      before = frames;
    }
    return (BytesBuilder(copy: false)
          ..add(header.buffer.asUint8List())
          ..add(bits.bytes))
        .takeBytes();
  }
}
