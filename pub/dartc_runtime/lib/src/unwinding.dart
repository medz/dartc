part of '../dartc_runtime.dart';

/// Finds where a thrown value is caught, in most programs and in those with
/// wider numbers in the tables.
const searchHandler = Declaration(
  library: 'dartc:runtime',
  name: 'searchHandler',
);
const searchLarge = Declaration(library: 'dartc:runtime', name: 'searchLarge');

/// What those call for code that a table does not have.
const strayThrow = Declaration(library: 'dartc:runtime', name: 'strayThrow');

typedef _Exit = (int saved, int distance);

/// The units of an [UnwindTable] and whether its numbers are for a program that
/// [isLarge]. A call has at least two bytes, so the unit of its last byte, which
/// has two to the power of [unit] bytes, tells it from every other call: four
/// bytes on ARM64 and two on x64.
final class const UnwindLayout._(
  final int unit, {
  required final bool isLarge,
}) {
  /// The functions of a program leave their frames by [exits]. The runtime adds
  /// fewer than 64. Neighbours can share a range, but functions trade places
  /// after this, so each may need its own.
  factory({required int unit, required Iterable<(int, int)> exits}) => ._(
    unit,
    isLarge:
        stressesCollector ||
        unwindHeader + exits.length + 64 >= 1 << 16 ||
        exits.toSet().length + 64 >= 1 << 8,
  );

  /// The widths of the starts in a table and of the numbers of its exits.
  AccessWidth get starts => isLarge ? .word32 : .half;
  AccessWidth get numbers => isLarge ? .half : .byte;

  Declaration get search => isLarge ? searchLarge : searchHandler;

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
  final _starts = <int>[], _exits = <_Exit>[];

  bool get isEmpty => _starts.isEmpty;

  /// The final layout gives each position as a distance from [anchor].
  ({String anchor, void Function(int, _Exit) enter}) get output => (
    anchor: anchor,
    enter: (start, exit) {
      _starts.add(start);
      _exits.add(exit);
    },
  );

  /// The text of [length] bytes defines [symbols]. Code in front of a function
  /// is in the range before, and ranges with the same exit next to each other
  /// are one.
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
    for (var i = 0; i < _exits.length; i++) {
      final exit = _exits[i], isLast = i + 1 == _exits.length;
      if (!isLast && _exits[i + 1] == exit) continue;
      final last = (isLast ? end : _starts[i + 1]) - 1;
      while (starts.length <= last >> part) {
        starts.add(unwindHeader + ends.length);
      }
      ends.add(128 | last >> unit & 127);
      own.add(number(exit));
    }
    starts.add(unwindHeader + ends.length);
    // Eight ends are read at once, also after the last.
    ends.addAll(Uint8List(8 + (-ends.length & 3)));
    List<int> bytes(List<int> values, AccessWidth width) {
      if (values.any((v) => v >= 1 << 8 * width.bytes)) {
        throw StateError('The code has more ranges than its layout holds.');
      }
      return switch (width) {
        .byte => values,
        .half => Uint16List.fromList(values).buffer.asUint8List(),
        _ => Uint32List.fromList(values).buffer.asUint8List(),
      };
    }

    final ownAt =
        unwindHeader + ends.length + starts.length * layout.starts.bytes;
    final last = ownAt + own.length * layout.numbers.bytes, padding = -last & 3;
    return Uint8List.fromList([
      ...Uint32List.fromList([
        end,
        unwindHeader + ends.length,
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

/// Looks for the handler where the code of the program has no such address: in the
/// table of the module that has it, or else, for a frame of the program itself,
/// in that of the program. The code of neither ends the program, if that
/// [reports] what nobody catches.
LirFunction throwAcrossModules(
  String anchor,
  FeatureSpace modules, {
  required UnwindLayout layout,
  required bool reports,
}) {
  final f = WordBuilder(strayThrow), entry = f.block(3), other = f.block();
  final [object, frame, address] = entry.parameters;
  void search(WordBlock b, ValueId table, ValueId text) {
    final found = b.add(
      CallDirect(layout.search, [
        address,
        frame,
        table,
        text,
      ], signature: _found),
    );
    b.end = Return(found, [
      for (var i = 1; i < _found.resultLanes.length; i++)
        b.add(ResultLane(found, i)),
    ]);
  }

  final (inside, module, _) = modules.locate(f, entry, address, other.edge());
  search(inside, modules.table(inside, module, .handlers), module);
  final table = other.data(unwindEntries), text = other.data(anchor);
  if (!reports) {
    search(other, table, text);
    return f.finish(signature: _found);
  }
  final own = f.block(), lost = f.block();
  final call = other.offset(other.minus(address, text), -1);
  other.fork(
    other.below(call, other.load(table, .word32)),
    own.edge(),
    lost.edge(),
  );
  search(own, table, text);
  lost.end = Stop(lost.call(uncaughtObject, [object]));
  return f.finish(signature: _found);
}

const _found = CallSignature(resultLanes: [.word, .word, .word]);
