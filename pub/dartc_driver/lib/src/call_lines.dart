part of '../dartc_driver.dart';

extension on _FunctionLabels {
  /// What a trace tells of each call in [text], where [declared] has the name
  /// and the source of each function, also of one that became part of others.
  ///
  /// Words tell where the first function starts and how many bytes follow from
  /// there, as in the table of names, then how many keys and how many frames
  /// there are. Then come the keys in their order, a frame for each, and the
  /// frames. All keys count from the first function. That of a call is the byte
  /// before the address that it returns to, and that of a function its start.
  ///
  /// A frame has where its name lies, which ends in zero and lacks the last
  /// parenthesis, its line, and the frame around it if its function became part
  /// of that one's. Frames count from one, and zero is none. Line 0 is not known,
  /// and one below it is that of a function which makes a body go on after a
  /// wait.
  Uint8List _encodeLines(TextSection text, Map<Declaration, String> declared) {
    final functions = <int, String>{};
    for (final MapEntry(key: symbol, value: at) in text.symbols.entries) {
      if (names[symbol] case final name?) functions.putIfAbsent(at, () => name);
    }
    final starts = functions.keys.toList()..sort(), first = starts.first;
    final calls = [...text.lines]..sort((a, b) => a.offset - b.offset);
    final keys = <int>[], found = <int>[];
    final frames = <(String, int, int)>[], known = <(String, int, int), int>{};
    int frame(String name, int line, int around) {
      // A trace leaves out a function without a name, and one that only hands
      // on.
      if (name.isEmpty || line < 0) return around;
      final frame = (name, name == goesOn ? -1 : line, around);
      return known[frame] ??= (frames..add(frame)).length;
    }

    int framesOf(SourceLine line, String outermost) => frame(
      line.function == null ? outermost : declared[line.function] ?? '',
      line.line,
      switch (line.within) {
        null => 0,
        final within => framesOf(within, outermost),
      },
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
      for (; next < calls.length && calls[next].offset <= end; next++) {
        final (:offset, :line) = calls[next];
        add(offset - 1, framesOf(line as SourceLine, name));
      }
    }

    final words = 4 + 2 * keys.length + 3 * frames.length;
    final table = Int32List(words), texts = BytesBuilder(copy: false);
    table
      ..[0] = first - (base == null ? 0 : text.symbols[base]!)
      ..[1] = text.bytes.length - first
      ..[2] = keys.length
      ..[3] = frames.length
      ..setAll(4, keys)
      ..setAll(4 + keys.length, found);
    final places = <String, int>{};
    for (final (i, (name, line, around)) in frames.indexed) {
      final next = 4 * words + texts.length;
      final place = places.putIfAbsent(name, () => next);
      if (place == next) {
        texts
          ..add(ascii.encode(name))
          ..addByte(0);
      }
      table.setAll(4 + 2 * keys.length + 3 * i, [place, line, around]);
    }
    return (BytesBuilder(copy: false)
          ..add(table.buffer.asUint8List())
          ..add(texts.takeBytes()))
        .takeBytes();
  }
}
