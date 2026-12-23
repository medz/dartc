part of '../dartc_runtime.dart';

/// Finds where a thrown value is caught and restores what the frames up to
/// there have saved.
const findHandler = Declaration(library: 'dartc:runtime', name: 'findHandler');

/// The value of the last throw, until its handler has read it. Nothing can
/// allocate in between.
const caughtObject = 'dartc.caughtObject';
const unwindEntries = 'dartc.unwindEntries';

typedef _Exit = ({int saved, int distance});
typedef _Run = ({int returned, int? handler});
typedef _Function = ({int start, _Exit exit, List<_Run> runs});

/// The parts of an [UnwindTable]: two to the power of [bits] bytes of code, whose
/// first range has a number of [width].
final class const UnwindParts._(final int bits, final AccessWidth width) {
  /// Parts for [text] bytes of code, at most one for each of the [ranges]. The
  /// runtime adds fewer than 64 functions, whose ranges are not counted. The
  /// bits of a word beside [bits] are enough for the actions: a handler has a
  /// word and an exit two.
  factory({required int text, required int ranges}) {
    final all = ranges + 64, most = 32 - (4 * all).bitLength;
    var bits = 1;
    while (bits < most && text >> bits > ranges) {
      bits++;
    }
    // A part has one start and adds at most one range.
    final words = 2 * ((text >> bits) + all);
    return ._(bits, words < 1 << 16 ? .half : .word32);
  }
}

/// Finds what a throw does at each return address in a program with handlers.
///
/// The text is divided into parts of [parts]. Its length and the offset of the actions
/// come first, then for each part the number of the word before its first range. The ranges follow in order, and one
/// ends where its part does. The high bits of a range have its last byte in
/// the part, and the low ones the number of its action, from one on, or zero
/// where leaving takes no more than the frame record. An action is a word,
/// twice the place of a handler less one, or two: twice the registers by bit
/// and the bytes from the record down to the first of them.
final class UnwindTable(final String anchor, final UnwindParts parts) {
  final _functions = <_Function>[];

  bool get isEmpty => _functions.isEmpty;

  /// The final layout gives each position as a distance from [anchor].
  ({String anchor, void Function(int, _Exit) enter, void Function(_Run) handle})
  get output => (anchor: anchor, enter: _enter, handle: _handle);

  void _enter(int start, _Exit exit) =>
      _functions.add((start: start, exit: exit, runs: []));

  /// The function entered last has the calls of [run].
  void _handle(_Run run) => _functions.last.runs.add(run);

  /// The ranges up to [end], those next to each other as one if a throw does
  /// the same there. Code between two functions is never in a range with a
  /// handler.
  List<({int end, int? handler, _Exit? exit})> _ranges(int end) {
    final ranges = <({int end, int? handler, _Exit? exit})>[];
    void reach(int end, int? handler, _Exit exit) {
      final needed = handler == null && exit.saved != 0 ? exit : null;
      if (ranges.lastOrNull case final last?
          when last.handler == handler && last.exit == needed) {
        ranges.removeLast();
      }
      ranges.add((end: end, handler: handler, exit: needed));
    }

    for (final (i, (:start, :exit, :runs)) in _functions.indexed) {
      if (i == 0 && start != 0) reach(start, null, exit);
      for (final (:returned, :handler) in runs) {
        reach(returned, handler, exit);
      }
      final next = i + 1 < _functions.length ? _functions[i + 1].start : end;
      if ((ranges.lastOrNull?.end ?? 0) < next) reach(next, null, exit);
    }
    return ranges;
  }

  /// The text of [length] bytes defines [symbols].
  Uint8List finish(Map<String, int> symbols, int length) {
    final end = length - symbols[anchor]!;
    final actions = <int>[], numbers = <Object, int>{};
    int action(int? handler, _Exit? exit) => switch (handler ?? exit) {
      null => 0,
      final what => numbers.putIfAbsent(what, () {
        final number = actions.length + 1;
        actions.addAll([
          if (handler != null)
            2 * handler - 1
          else ...[
            2 * exit!.saved,
            exit.distance,
          ],
        ]);
        return number;
      }),
    };
    final UnwindParts(:bits, :width) = parts;
    final count = (end - 1 >> bits) + 1;
    final starts = width == .half
        ? Uint16List(count + 1 & -2)
        : Uint32List(count);
    final first = 2 + starts.lengthInBytes ~/ 4, words = <int>[];
    var from = 0;
    for (final (end: until, :handler, :exit) in _ranges(end)) {
      final number = action(handler, exit);
      while (from < until) {
        if (from & (1 << bits) - 1 == 0) {
          starts[from >> bits] = first + words.length - 1;
        }
        final part = (from >> bits) + 1 << bits;
        from = until < part ? until : part;
        words.add(((from - 1) << 32 - bits).toUnsigned(32) | number);
      }
    }
    return Uint32List.fromList([
      end,
      4 * (first + words.length - 1),
      ...Uint32List.sublistView(starts),
      ...words,
      ...actions,
    ]).buffer.asUint8List();
  }
}

/// The body of [findHandler]. It receives the value, the address after the
/// call that threw and the frame record there, and returns the value with the
/// address of the handler, its frame record and zero. A frame on the way that
/// saved registers comes first, with their place, the record and the registers
/// by bit. The caller loads them and goes on from the next frame. If no frame
/// of this image has a handler, [uncaughtObject] ends the program above all of
/// them. The tables have [parts]. An image that never [reports]
/// catches everything it throws.
LirFunction handlerSearch(
  String anchor, {
  required UnwindParts parts,
  required bool reports,
  FeatureSpace? features,
}) {
  final f = WordBuilder(findHandler), entry = f.block(3);
  // A frame without registers or handlers leads to the next by one jump.
  final left = f.block(), walk = f.block(2);
  final leave = f.block(), caught = f.block();
  final [object, returning, record] = entry.parameters;
  entry.write(entry.add(DataAddress(caughtObject)), 0, object);
  final own = _unwindImage(
    entry,
    entry.add(DataAddress(unwindEntries)),
    entry.offset(entry.add(DataAddress(anchor)), 1),
  );
  entry.end = Jump(walk.edge([returning, record]));

  final [address, frame] = walk.parameters;
  Edge outward(WordBlock from) =>
      walk.edge([from.read(frame, 8), from.read(frame, 0)]);
  WordBlock lost() {
    final block = f.block();
    block.end = Stop(block.add(CallDirect(uncaughtObject, [object])));
    return block;
  }

  final (:inside, :call, image: (:table, :text, :length, :starts)) = _imageOf(
    f,
    walk,
    address,
    own,
    reports ? lost : null,
    features,
  );
  final (known, range) = _rangeOf(f, inside, call, starts, parts, table);
  final number = known.add(
    AndI64(range, known.number((1 << 32 - parts.bits) - 1)),
  );
  final other = f.block();
  known.end = Branch(number, other.edge(), left.edge());
  left.end = Jump(outward(left));
  final actions = other.add(
    AddI64(table, other.add(LoadWord(table, .word32, 4))),
  );
  final at = other.advance(actions, number, 4);
  final action = other.add(LoadWord(at, .word32));
  other.end = Branch(
    other.add(AndI64(action, other.number(1))),
    caught.edge(),
    leave.edge(),
  );

  final distance = leave.add(LoadWord(at, .word32, 4));
  leave.end = Return(object, [
    leave.add(SubI64(frame, distance)),
    frame,
    leave.add(ShiftRightI64(action, 1)),
  ]);

  final handler = caught.add(ShiftRightI64(action, 1));
  caught.end = Return(object, [
    caught.add(AddI64(text, handler)),
    frame,
    caught.number(0),
  ]);
  return f.finish(
    signature: const CallSignature(resultLanes: [.word, .word, .word, .word]),
  );
}

/// An unwind `table` and what the last byte of a call counts from: one past the
/// start of the `text`, for the address after the call.
typedef _UnwindImage = ({
  ValueId table,
  ValueId text,
  ValueId length,
  ValueId starts,
});

_UnwindImage _unwindImage(WordBlock b, ValueId table, ValueId text) => (
  table: table,
  text: text,
  length: b.add(LoadWord(table, .word32)),
  starts: b.offset(table, 8),
);

/// Goes on from [walk] where the code at [address] is known to be in the
/// [own] image or in a module. Any other code leads to [lost], if there can
/// be some. The last byte of the call tells its place, as a function can end
/// in it.
({WordBlock inside, ValueId call, _UnwindImage image}) _imageOf(
  WordBuilder f,
  WordBlock walk,
  ValueId address,
  _UnwindImage own,
  WordBlock Function()? lost,
  FeatureSpace? features,
) {
  (WordBlock, ValueId) within(WordBlock b) {
    final call = b.add(SubI64(address, own.text));
    if (lost == null) return (b, call);
    final inside = f.block();
    b.end = Branch(
      b.add(UnsignedLessI64(call, own.length)),
      inside.edge(),
      lost().edge(),
    );
    return (inside, call);
  }

  if (features == null) {
    final (inside, call) = within(walk);
    return (inside: inside, call: call, image: own);
  }
  final other = f.block(), known = f.block(3);
  final (found, module, at) = features.locate(f, walk, address, other.edge());
  found.end = Jump(
    known.edge([
      features.table(found, module, .handlers),
      found.offset(module, 1),
      found.offset(at, -1),
    ]),
  );
  final (inside, distance) = within(other);
  inside.end = Jump(known.edge([own.table, own.text, distance]));
  final [table, text, call] = known.parameters;
  return (inside: known, call: call, image: _unwindImage(known, table, text));
}

/// The word of the range in [table] of the [call], and where it is known.
(WordBlock, ValueId) _rangeOf(
  WordBuilder f,
  WordBlock from,
  ValueId call,
  ValueId starts,
  UnwindParts parts,
  ValueId table,
) {
  final search = f.block(1), known = f.block();
  final UnwindParts(:bits, :width) = parts;
  final part = from.add(ShiftRightI64(call, bits));
  final first = from.add(
    LoadWord(from.advance(starts, part, width.bytes), width),
  );
  // Most calls are in one of the first two ranges, told without a jump.
  final before = from.advance(table, first, 4);
  final place = from.add(
    ShiftRightI64(from.add(ShiftLeftI64(call, from.number(64 - bits))), 32),
  );
  final passed = from.add(
    UnsignedLessI64(from.add(LoadWord(before, .word32, 4)), place),
  );
  from.end = Jump(search.edge([from.advance(before, passed, 4)]));
  final at = search.offset(search.parameters.single, 4);
  final range = search.add(LoadWord(at, .word32));
  search.end = Branch(
    search.add(UnsignedLessI64(range, place)),
    search.edge([at]),
    known.edge(),
  );
  return (known, range);
}
