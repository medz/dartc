part of '../dartc_runtime.dart';

/// Finds where a thrown value is caught and restores what the frames up to
/// there have saved.
const findHandler = (library: 'dartc:runtime', name: 'findHandler');
const _findEntry = (library: 'dartc:runtime', name: 'findUnwindEntry');

/// The value of the last throw, until its handler has read it. Nothing can
/// allocate in between.
const caughtObject = 'dartc.caughtObject';
const unwindEntries = 'dartc.unwindEntries';

typedef _Exit = ({int saved, int distance, int frame});

/// Finds the frame of each return address in a program with handlers. A call
/// without a handler has no entry, and functions that leave their frames in
/// the same way share one when they are neighbours.
///
/// The counts of handlers and of functions come first. The handlers follow
/// by return address, then the functions by start, each with the offset of
/// what it saves: the registers by bit, the bytes from the frame record down
/// to the first and those down to the stack pointer. The offset is odd where
/// a function has a handler, so that other frames need one search. Zero ends
/// the text.
final class UnwindTable(final String anchor) {
  final _handlers = <int>[], _functions = <int>[], _exits = <int>[];
  final _shared = <_Exit, int>{};
  _Exit? _last;

  /// The final layout gives each position as a distance from [anchor].
  ({
    String anchor,
    void Function(int, _Exit) enter,
    void Function(({int returned, int handler})) handle,
  })
  get output => (anchor: anchor, enter: _enter, handle: _handle);

  void _enter(int start, _Exit exit) {
    if (exit == _last) return;
    _last = exit;
    final index = _shared.putIfAbsent(exit, () {
      final (:saved, :distance, :frame) = exit;
      _exits.addAll([saved, distance, frame]);
      return _shared.length;
    });
    _functions.addAll([start, 12 * index]);
  }

  /// The function entered last has the call of [site].
  void _handle(({int returned, int handler}) site) {
    _handlers.addAll([site.returned, site.handler]);
    _functions.last |= 1;
  }

  /// The text of [length] bytes defines [symbols].
  Uint8List finish(Map<String, int> symbols, int length) {
    final exits = 4 * (2 + _handlers.length + _functions.length + 2);
    return Uint32List.fromList([
      _handlers.length ~/ 2,
      _functions.length ~/ 2 + 1,
      ..._handlers,
      for (var i = 0; i < _functions.length; i += 2) ...[
        _functions[i],
        exits + _functions[i + 1],
      ],
      ...[length - symbols[anchor]!, 0],
      ..._exits,
    ]).buffer.asUint8List();
  }
}

/// The preserved registers of a target, by the frames that save them: a word
/// each, at the address [step] bytes after the one before.
typedef PreservedBank = ({int words, int step});

/// The functions of [findHandler]. Its bank receives the preserved words and
/// then the frame and stack pointers of the handler, whose address it
/// returns. If no frame of this image has one, [uncaughtObject] ends the
/// program before any frame is left. An image that never [reports] catches
/// everything it throws.
List<LirFunction> unwindServices(
  PreservedBank bank,
  String anchor, {
  required bool reports,
}) => [_handlerSearch(bank, anchor, reports: reports), _entrySearch()];

LirFunction _handlerSearch(
  PreservedBank registers,
  String anchor, {
  required bool reports,
}) {
  final f = WordBuilder(findHandler), entry = f.block(3);
  final walk = f.block(1), known = f.block(), leave = f.block(1);
  final search = f.block();
  final restore = f.block(2), word = f.block();
  final caught = f.block();
  final [object, bank, record] = entry.parameters;
  entry.write(entry.add(DataAddress(caughtObject)), 0, object);
  final table = entry.add(DataAddress(unwindEntries));
  final text = entry.add(DataAddress(anchor));
  final handlers = entry.add(LoadWord(table, .word32));
  final functions = entry.add(LoadWord(table, .word32, 4));
  final sites = entry.offset(table, 8);
  final starts = entry.advance(sites, handlers, 8);
  entry.end = Jump(walk.edge([record]));

  final at = walk.parameters.single;
  final pc = walk.add(SubI64(walk.read(at, 8), text));
  final frame = walk.read(at, 0);
  final owner = walk.add(CallDirect(_findEntry, [starts, functions, pc]));
  final offset = walk.add(LoadWord(owner, .word32, 4));
  if (reports) {
    final lost = f.block();
    lost.end = Return(lost.add(CallDirect(uncaughtObject, [object])));
    walk.end = Branch(offset, known.edge(), lost.edge());
  } else {
    walk.end = Jump(known.edge());
  }

  final exit = known.add(AddI64(table, offset));
  final catches = known.add(AndI64(offset, known.number(1)));
  known.end = Branch(catches, search.edge(), leave.edge([exit]));
  final marked = search.offset(exit, -1);
  final site = search.add(CallDirect(_findEntry, [sites, handlers, pc]));
  final returned = search.add(LoadWord(site, .word32));
  search.end = Branch(
    search.add(EqualI64(returned, pc)),
    caught.edge(),
    leave.edge([marked]),
  );

  final [saves] = leave.parameters;
  final first = leave.add(LoadWord(saves, .word32, 4));
  leave.end = Jump(
    restore.edge([
      leave.add(LoadWord(saves, .word32)),
      leave.add(SubI64(frame, first)),
    ]),
  );
  final [saved, source] = restore.parameters;
  restore.end = Branch(saved, word.edge(), walk.edge([frame]));
  final i = word.add(CountZerosI64(saved, trailing: true));
  word.write(word.advance(bank, i, 8), 0, word.read(source, 0));
  word.end = Jump(
    restore.edge([
      word.add(AndI64(saved, word.offset(saved, -1))),
      word.offset(source, registers.step),
    ]),
  );

  final below = caught.add(LoadWord(marked, .word32, 8));
  caught.write(bank, 8 * registers.words, frame);
  caught.write(bank, 8 * registers.words + 8, caught.add(SubI64(frame, below)));
  final handler = caught.add(LoadWord(site, .word32, 4));
  caught.end = Return(caught.add(AddI64(text, handler)));
  return f.finish();
}

/// The last of [count] entries that starts at or before a position, or the
/// first one if none does. Each step halves what is left.
LirFunction _entrySearch() {
  final f = WordBuilder(_findEntry), entry = f.block(3);
  final loop = f.block(2), half = f.block(), found = f.block();
  final [first, count, position] = entry.parameters;
  entry.end = Jump(loop.edge([first, count]));
  final [low, left] = loop.parameters;
  loop.end = Branch(
    loop.add(UnsignedLessI64(loop.number(1), left)),
    half.edge(),
    found.edge(),
  );
  final step = half.add(UnsignedDivideI64(left, half.number(2)));
  final middle = half.advance(low, step, 8);
  final past = half.add(
    UnsignedLessI64(position, half.add(LoadWord(middle, .word32))),
  );
  half.end = Jump(
    loop.edge([
      half.add(SelectI64(past, low, middle)),
      half.add(SubI64(left, step)),
    ]),
  );
  found.end = Return(low);
  return f.finish();
}
