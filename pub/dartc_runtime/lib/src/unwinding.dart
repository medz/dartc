part of '../dartc_runtime.dart';

/// Finds where a thrown value is caught and restores what the frames up to
/// there have saved.
const findHandler = Declaration(library: 'dartc:runtime', name: 'findHandler');

typedef _Exit = (int saved, int distance);

/// The bytes before the ends in an [UnwindTable].
const _unwindHeader = 16;

/// The units of an [UnwindTable] and the widths of its [starts] and of the
/// [numbers] of its exits. A call has at least two bytes, so the unit of its
/// last byte, which has two to the power of [unit] bytes, tells it from every
/// other call: four bytes on ARM64 and two on x64.
final class const UnwindLayout._(
  final int unit,
  final AccessWidth starts,
  final AccessWidth numbers,
) {
  /// The code has at most [ranges] with [exits] and those of the runtime, which
  /// adds fewer than 64 functions.
  factory({required int unit, required int ranges, required int exits}) => ._(
    unit,
    _unwindHeader + ranges + 64 < 1 << 16 ? .half : .word32,
    exits + 64 < 1 << 8 ? .byte : .half,
  );

  /// A part of the code has 128 units.
  int get part => unit + 7;
}

/// Finds how a throw leaves the frame of each return address without a handler.
///
/// The code is divided into ranges that a throw leaves in one way, and into
/// parts of [layout]. A byte has the last unit of a range in the part where it
/// ends, and its high bit is set, so that one subtraction compares eight.
///
/// The length of the text and the places of the starts, the numbers and the
/// exits come first, and then the ends in order. The starts have the place of
/// the first end in each part or after it, and that after the last. A range
/// has the number of its exit, from one on, or zero where leaving takes no more
/// than the frame record. An exit has two words: the registers by bit and the
/// bytes from the record down to the first of them.
final class UnwindTable(final String anchor, final UnwindLayout layout) {
  final _functions = <(int start, _Exit)>[];

  bool get isEmpty => _functions.isEmpty;

  /// The final layout gives each position as a distance from [anchor].
  ({String anchor, void Function(int, _Exit) enter}) get output =>
      (anchor: anchor, enter: (start, exit) => _functions.add((start, exit)));

  /// The ranges up to [end], those next to each other as one if they have the
  /// same exit. Code in front of a function is in the range before.
  List<(int end, _Exit)> _ranges(int end) {
    final ranges = <(int end, _Exit)>[];
    for (var i = 0; i < _functions.length; i++) {
      final (_, exit) = _functions[i];
      if (ranges.lastOrNull?.$2 == exit) ranges.removeLast();
      final next = i + 1 < _functions.length ? _functions[i + 1].$1 : end;
      ranges.add((next, exit));
    }
    return ranges;
  }

  /// The text of [length] bytes defines [symbols].
  Uint8List finish(Map<String, int> symbols, int length) {
    final end = length - symbols[anchor]!;
    final exits = <int>[], numbers = <Object, int>{};
    int number(_Exit exit) => exit.$1 == 0
        ? 0
        : numbers.putIfAbsent(exit, () {
            exits.addAll([exit.$1, exit.$2]);
            return exits.length ~/ 2;
          });
    final UnwindLayout(:unit, :part) = layout;
    final starts = <int>[], ends = <int>[], own = <int>[];
    for (final (until, exit) in _ranges(end)) {
      final last = until - 1;
      while (starts.length <= last >> part) {
        starts.add(_unwindHeader + ends.length);
      }
      ends.add(128 | last >> unit & 127);
      own.add(number(exit));
    }
    starts.add(_unwindHeader + ends.length);
    // Eight ends are read at once, also after the last.
    ends.addAll(Uint8List(8 + (-ends.length & 3)));
    List<int> bytes(List<int> values, AccessWidth width) => switch (width) {
      .byte => values,
      .half => Uint16List.fromList(values).buffer.asUint8List(),
      _ => Uint32List.fromList(values).buffer.asUint8List(),
    };
    final ownAt =
        _unwindHeader + ends.length + starts.length * layout.starts.bytes;
    final last = ownAt + own.length * layout.numbers.bytes, padding = -last & 3;
    return Uint8List.fromList([
      ...Uint32List.fromList([
        end,
        _unwindHeader + ends.length,
        ownAt,
        last + padding,
      ]).buffer.asUint8List(),
      ...ends,
      ...bytes(starts, layout.starts),
      ...bytes(own, layout.numbers),
      ...Uint8List(padding),
      ...Uint32List.fromList(exits).buffer.asUint8List(),
    ]);
  }
}

/// The body of [findHandler]. It receives the value, the address after the
/// call that threw and the frame record there, and returns the value with the
/// address of the handler, its frame record and zero. A frame on the way that
/// saved registers comes first, with their place, the record and the registers
/// by bit. The caller loads them and goes on from the next frame. If no frame
/// of this image has a handler, [uncaughtObject] ends the program above all of
/// them. The tables have [layout], and a [mark] tells the handler of a call. An
/// image that never [reports] catches everything it throws.
LirFunction handlerSearch(
  String anchor, {
  required UnwindLayout layout,
  required CatchMark mark,
  required bool reports,
  FeatureSpace? features,
}) {
  final f = WordBuilder(findHandler), entry = f.block(3);
  // A frame without registers or handlers leads to the next by one jump.
  final passing = f.block(), walk = f.block(2);
  final leave = f.block();
  final [object, returning, record] = entry.parameters;
  entry.write(entry.add(DataAddress(caughtObject)), 0, object);
  final own = _unwindImage(
    entry,
    entry.add(DataAddress(unwindEntries)),
    entry.offset(entry.add(DataAddress(anchor)), 1),
    layout.numbers,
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

  final (:inside, :call, :image) = _imageOf(
    f,
    walk,
    address,
    own,
    reports ? lost : null,
    features,
    layout.numbers,
  );
  final passed = _pastMark(f, inside, address, frame, object, mark);
  final (known, range) = _rangeOf(f, passed, call, image, layout);
  final width = layout.numbers;
  final number = known.add(
    LoadWord(known.advance(image.numbers, range, width.bytes), width),
  );
  known.end = Branch(number, leave.edge(), passing.edge());
  passing.end = Jump(outward(passing));

  _leave(leave, image.table, number, frame, object);
  return f.finish(
    signature: const CallSignature(resultLanes: [.word, .word, .word, .word]),
  );
}

/// Returns the handler of the call that returns to [address] if it has a [mark],
/// and gives where it has none.
WordBlock _pastMark(
  WordBuilder f,
  WordBlock from,
  ValueId address,
  ValueId frame,
  ValueId object,
  CatchMark mark,
) {
  final (:mask, :bits, :left, :right, :after) = mark;
  final caught = f.block(), passed = f.block();
  final code = from.add(LoadWord(address, .word));
  final marked = from.add(AndI64(code, from.number(mask)));
  from.end = Branch(
    from.add(SubI64(marked, from.number(bits))),
    passed.edge(),
    caught.edge(),
  );
  final high = caught.add(ShiftLeftI64(code, caught.number(left)));
  final distance = caught.add(ShiftRightI64(high, right, signed: true));
  caught.end = Return(object, [
    caught.offset(caught.add(AddI64(address, distance)), after),
    frame,
    caught.number(0),
  ]);
  return passed;
}

/// Returns what [frame] saved, as the exit with [number] in [table] tells.
void _leave(
  WordBlock b,
  ValueId table,
  ValueId number,
  ValueId frame,
  ValueId object,
) {
  final exit = b.advance(
    b.add(AddI64(table, b.add(LoadWord(table, .word32, 12)))),
    b.add(SubI64(number, b.number(1))),
    8,
  );
  final below = b.add(LoadWord(exit, .word32, 4));
  b.end = Return(object, [
    b.add(SubI64(frame, below)),
    frame,
    b.add(LoadWord(exit, .word32)),
  ]);
}

/// An unwind `table` and what the last byte of a call counts from: one past the
/// start of the `text`, for the address after the call. The `numbers` count from
/// the place of an end in the table.
typedef _UnwindImage = ({
  ValueId table,
  ValueId text,
  ValueId length,
  ValueId starts,
  ValueId numbers,
});

_UnwindImage _unwindImage(
  WordBlock b,
  ValueId table,
  ValueId text,
  AccessWidth width,
) => (
  table: table,
  text: text,
  length: b.add(LoadWord(table, .word32)),
  starts: b.add(AddI64(table, b.add(LoadWord(table, .word32, 4)))),
  numbers: b.offset(
    b.add(AddI64(table, b.add(LoadWord(table, .word32, 8)))),
    -_unwindHeader * width.bytes,
  ),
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
  AccessWidth width,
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
  return (
    inside: known,
    call: call,
    image: _unwindImage(known, table, text, width),
  );
}

/// The place in the table of [image] with the end of the range of [call], and
/// where it is known.
(WordBlock, ValueId) _rangeOf(
  WordBuilder f,
  WordBlock from,
  ValueId call,
  _UnwindImage image,
  UnwindLayout layout,
) {
  const each = 0x0101010101010101;
  final search = f.block(1), known = f.block();
  final UnwindLayout(:unit, starts: width, :part) = layout;
  final start = from.advance(
    image.starts,
    from.add(ShiftRightI64(call, part)),
    width.bytes,
  );
  final first = from.add(LoadWord(start, width));
  final next = from.add(LoadWord(start, width, width.bytes));
  final own = from.add(
    AndI64(from.add(ShiftRightI64(call, unit)), from.number(127)),
  );
  final eight = from.add(MulI64(own, from.number(each)));
  from.end = Jump(search.edge([first]));

  final [at] = search.parameters;
  final ends = search.add(LoadWord(search.add(AddI64(image.table, at)), .word));
  final reached = search.add(
    AndI64(search.add(SubI64(ends, eight)), search.number(each << 7)),
  );
  final before = search.shiftedRight(
    search.add(CountZerosI64(reached, trailing: true)),
    3,
  );
  // Those of the next part do not count. A range without an end in this
  // part is the first of them.
  final range = search.smaller(search.add(AddI64(at, before)), next);
  final others = search.offset(at, 8);
  search.end = Branch(
    search.add(SubI64(range, others)),
    known.edge(),
    search.edge([others]),
  );
  return (known, range);
}
