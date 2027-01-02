part of '../dartc_driver.dart';

/// What traces tell of each call in the text of a program.
///
/// A place tells what a trace calls the function and its source, without the
/// last parenthesis. One below line 0 is that of a function which makes a body
/// go on after a wait.
final class _CallLines(
  /// Where the first function starts in the text, and how many bytes follow
  /// from there.
  final int _first,
  final int _length,

  /// The byte before the address that each call returns to, and where each
  /// function starts, counted from the first function and in order.
  final List<int> _keys,

  /// The number of the place for each key.
  final List<int> _found,
  final List<SourcePlace> _frames, {

  /// Where each function and other code starts, in the same way, and the names.
  required final List<int> starts,
  required final List<String> names,
}) {
  /// This as words, which tell where the first function starts, counted from
  /// [first], how many bytes follow from there, and how many keys and how many
  /// frames there are. Then come the keys, a frame for each, and the frames,
  /// whose names lie behind them and end in zero. With [others], a frame has
  /// one more word for them.
  Uint8List table({int first = 0, bool others = false}) {
    final size = others ? 4 : 3, count = _keys.length;
    final words = 4 + 2 * count + size * _frames.length;
    final table = Int32List(words), texts = BytesBuilder(copy: false);
    table
      ..[0] = _first - first
      ..[1] = _length
      ..[2] = count
      ..[3] = _frames.length
      ..setAll(4, _keys)
      ..setAll(4 + count, _found);
    final places = <String, int>{};
    for (final (i, (name, line, around, other)) in _frames.indexed) {
      final next = 4 * words + texts.length;
      final place = places.putIfAbsent(name, () => next);
      if (place == next) {
        texts
          ..add(utf8.encode(name))
          ..addByte(0);
      }
      final at = 4 + 2 * count + size * i;
      table.setAll(at, [place, line, around]);
      if (others) table[at + 3] = other;
    }
    return (BytesBuilder(copy: false)
          ..add(table.buffer.asUint8List())
          ..add(texts.takeBytes()))
        .takeBytes();
  }
}

extension on _FunctionLabels {
  /// What traces tell of each call in [text], where [declared] has the name and
  /// the source of each function, also of one that became part of others.
  _CallLines _linesIn(TextSection text, Map<Declaration, String> declared) {
    // The file also tells where code starts that has no name in a trace, and
    // counts from the first of all, as the table of names does.
    final functions = <int, String>{}, noted = notesLines ? '' : null;
    for (final MapEntry(key: symbol, value: at) in text.symbols.entries) {
      if (names[symbol] ?? noted case final name?) {
        functions.putIfAbsent(at, () => name);
      }
    }
    final starts = functions.keys.toList()..sort(),
        first = starts.firstOrNull ?? 0;
    // Code that several functions share has the lines of each.
    final lines = <int, SourceLine>{};
    for (final (:offset, :line as SourceLine, isNoted: _) in text.lines) {
      lines[offset] = lines[offset]?.or(line) ?? line;
    }
    final calls = lines.keys.toList()..sort();
    final keys = <int>[], found = <int>[];
    final frames = <SourcePlace>[], known = <SourcePlace, int>{};
    int frame(String name, int line, int around, [int other = 0]) {
      // A trace leaves out a function without a name, and one that only hands
      // on.
      if (name.isEmpty || line < 0) return around;
      final frame = (name, name == goesOn ? -1 : line, around, other);
      return known[frame] ??= (frames..add(frame)).length;
    }

    int framesOf(SourceLine line, String outermost, [int other = 0]) => frame(
      line.function == null ? outermost : declared[line.function] ?? '',
      line.line,
      switch (line.within) {
        null => 0,
        final within => framesOf(within, outermost),
      },
      line.others.reversed.fold(
        other,
        (next, line) => framesOf(line, outermost, next),
      ),
    );

    void add(int at, int frame) {
      if (frame == 0) return;
      keys.add(at - first);
      found.add(frame);
    }

    var next = 0;
    for (final (i, start) in starts.indexed) {
      final end = i + 1 < starts.length ? starts[i + 1] : text.bytes.length;
      final name = functions[start]!;
      add(start, frame(name, 0, 0));
      for (; next < calls.length && calls[next] <= end; next++) {
        add(calls[next] - 1, framesOf(lines[calls[next]]!, name));
      }
    }
    return _CallLines(
      first,
      text.bytes.length - first,
      keys,
      found,
      frames,
      starts: [for (final start in starts) start - first],
      names: [for (final start in starts) functions[start]!],
    );
  }
}
