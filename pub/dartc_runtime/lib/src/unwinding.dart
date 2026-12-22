part of '../dartc_runtime.dart';

/// Finds where a thrown value is caught and restores what the frames up to
/// there have saved.
const findHandler = (library: 'dartc:runtime', name: 'findHandler');

/// The value of the last throw, until its handler has read it. Nothing can
/// allocate in between.
const caughtObject = 'dartc.caughtObject';
const unwindEntries = 'dartc.unwindEntries';

/// Marks the first word of an exit. It is above every address in the text.
const _exitMark = 0x80000000;

typedef _Exit = ({int saved, int distance, int frame});

/// Finds the frame of each return address in a program with handlers. A call
/// without a handler has no entry, and functions that leave their frames in
/// the same way share one when they are neighbours.
///
/// The text is divided into parts of a power of two of bytes, one for at least
/// two functions on average. That power and the length of the text come first,
/// then for each part the offset of the function that its first byte is in.
/// The functions follow by start, each with the offset of how it leaves, and
/// the end of the text is the last start. A way to leave has the bytes from
/// the frame record down to the stack pointer, the registers by bit and the
/// bytes from the record down to the first of them. The calls with a handler
/// follow, each by its return address and with the handler's, up to the next
/// word with [_exitMark].
final class UnwindTable(final String anchor) {
  final _functions = <({int start, _Exit exit, List<int> sites})>[];

  /// The final layout gives each position as a distance from [anchor].
  ({
    String anchor,
    void Function(int, _Exit) enter,
    void Function(({int returned, int handler})) handle,
  })
  get output => (anchor: anchor, enter: _enter, handle: _handle);

  void _enter(int start, _Exit exit) {
    if (_functions.lastOrNull?.exit == exit) return;
    _functions.add((start: start, exit: exit, sites: []));
  }

  /// The function entered last has the call of [site].
  void _handle(({int returned, int handler}) site) =>
      _functions.last.sites.addAll([site.returned, site.handler]);

  /// The text of [length] bytes defines [symbols].
  Uint8List finish(Map<String, int> symbols, int length) {
    final end = length - symbols[anchor]!, count = _functions.length;
    var shift = 0;
    while (2 * (end - 1 >> shift) >= count) {
      shift++;
    }
    final first = 2 + (end - 1 >> shift) + 1;
    final words = [shift, end];
    for (var at = 0; words.length < first;) {
      final start = words.length - 2 << shift;
      while (at + 1 < count && _functions[at + 1].start <= start) {
        at++;
      }
      words.add(4 * (first + 2 * at));
    }
    final exits = <int>[], shared = <_Exit, int>{};
    int leave(_Exit exit, List<int> sites) {
      final at = 4 * (first + 2 * count + 1 + exits.length);
      final (:saved, :distance, :frame) = exit;
      exits.addAll([_exitMark | frame, saved, distance, ...sites]);
      return at;
    }

    for (final (:start, :exit, :sites) in _functions) {
      words.addAll([
        start,
        sites.isEmpty
            ? shared.putIfAbsent(exit, () => leave(exit, sites))
            : leave(exit, sites),
      ]);
    }
    return Uint32List.fromList([...words, end, ...exits, _exitMark]).buffer
        .asUint8List();
  }
}

/// The preserved registers of a target, by the frames that save them: a word
/// each, at the address [step] bytes after the one before.
typedef PreservedBank = ({int words, int step});

/// The body of [findHandler]. Its [bank] receives the preserved words and
/// then the frame and stack pointers of the handler, whose address it
/// returns. If no frame of this image has one, [uncaughtObject] ends the
/// program before any frame is left. An image that never [reports] catches
/// everything it throws.
LirFunction handlerSearch(
  PreservedBank registers,
  String anchor, {
  required bool reports,
}) {
  final f = WordBuilder(findHandler), entry = f.block(3);
  final walk = f.block(1), inside = f.block(), leave = f.block();
  final search = f.block(1), above = f.block(), next = f.block();
  final restore = f.block(2), caught = f.block();
  final [object, bank, record] = entry.parameters;
  entry.write(entry.add(DataAddress(caughtObject)), 0, object);
  final table = entry.add(DataAddress(unwindEntries));
  final text = entry.add(DataAddress(anchor));
  final shift = entry.add(LoadWord(table, .word32));
  final length = entry.add(LoadWord(table, .word32, 4));
  final starts = entry.offset(table, 8);
  entry.end = Jump(walk.edge([record]));

  final at = walk.parameters.single;
  final pc = walk.add(SubI64(walk.read(at, 8), text));
  final frame = walk.read(at, 0);
  if (reports) {
    final lost = f.block();
    lost.end = Return(lost.add(CallDirect(uncaughtObject, [object])));
    walk.end = Branch(
      walk.add(UnsignedLessI64(pc, length)),
      inside.edge(),
      lost.edge(),
    );
  } else {
    walk.end = Jump(inside.edge());
  }

  final (known, own) = _functionOf(f, inside, pc, starts, shift, table);
  final offset = known.add(LoadWord(own, .word32, 4));
  final exit = known.add(AddI64(table, offset));
  known.end = Jump(search.edge([exit]));
  // The sites begin after the three words of the exit.
  final [site] = search.parameters;
  final returned = search.add(LoadWord(site, .word32, 12));
  search.end = Branch(
    search.add(UnsignedLessI64(returned, pc)),
    next.edge(),
    above.edge(),
  );
  next.end = Jump(search.edge([next.offset(site, 8)]));
  above.end = Branch(
    above.add(EqualI64(returned, pc)),
    caught.edge(),
    leave.edge(),
  );

  final first = leave.add(LoadWord(exit, .word32, 8));
  leave.end = Jump(
    restore.edge([
      leave.add(LoadWord(exit, .word32, 4)),
      leave.add(SubI64(frame, first)),
    ]),
  );
  _restore(f, restore, bank, registers.step, walk.edge([frame]));

  final marked = caught.add(LoadWord(exit, .word32));
  final below = caught.add(AndI64(marked, caught.number(_exitMark - 1)));
  caught.write(bank, 8 * registers.words, frame);
  caught.write(bank, 8 * registers.words + 8, caught.add(SubI64(frame, below)));
  final handler = caught.add(LoadWord(site, .word32, 16));
  caught.end = Return(caught.add(AddI64(text, handler)));
  return f.finish();
}

/// The entry in [table] of the function that has [pc], and where it is known.
(WordBlock, ValueId) _functionOf(
  WordBuilder f,
  WordBlock from,
  ValueId pc,
  ValueId starts,
  ValueId shift,
  ValueId table,
) {
  final owner = f.block(1), later = f.block(), known = f.block();
  final part = from.add(ShiftRightByI64(pc, shift, signed: false));
  final start = from.add(LoadWord(from.advance(starts, part, 4), .word32));
  from.end = Jump(owner.edge([from.add(AddI64(table, start))]));
  final own = owner.parameters.single;
  final after = owner.add(LoadWord(own, .word32, 8));
  owner.end = Branch(
    owner.add(UnsignedLessI64(pc, after)),
    known.edge(),
    later.edge(),
  );
  later.end = Jump(owner.edge([later.offset(own, 8)]));
  return (known, own);
}

/// Copies to [bank] each register that a frame saved, from the first on.
void _restore(
  WordBuilder f,
  WordBlock loop,
  ValueId bank,
  int step,
  Edge done,
) {
  final word = f.block();
  final [saved, source] = loop.parameters;
  loop.end = Branch(saved, word.edge(), done);
  final i = word.add(CountZerosI64(saved, trailing: true));
  word.write(word.advance(bank, i, 8), 0, word.read(source, 0));
  word.end = Jump(
    loop.edge([
      word.add(AndI64(saved, word.offset(saved, -1))),
      word.offset(source, step),
    ]),
  );
}
