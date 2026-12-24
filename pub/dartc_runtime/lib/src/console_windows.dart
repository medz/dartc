part of '../console.dart';

/// Writes a line with a carriage return before every line feed, as [print]
/// tells for Windows. The text goes out by parts that end with a character, so
/// that a console can show each.
LirFunction _writeWindowsLine() {
  // Room for two bytes and a character more than what fills it.
  const capacity = 4096, full = capacity - 8;
  final f = WordBuilder(consoleLine), start = f.block(1);
  final text = start.parameters.single;
  final data = start.offset(text, 8), buffer = start.add(StackSpace(capacity));
  final end = start.add(AddI64(data, start.add(LoadWord(text, .word))));
  final limit = start.offset(buffer, full);
  final next = f.block(2), read = f.block(), feed = f.block();
  final put = f.block(1), whole = f.block(), flush = f.block();
  final look = f.block(), last = f.block(1);
  start.end = Jump(next.edge([data, buffer]));
  final [at, to] = next.parameters;
  next.end = Branch(next.add(SubI64(end, at)), read.edge(), last.edge([to]));
  const carriageReturn = 13, lineFeed = 10;
  final byte = read.add(LoadWord(at, .byte));
  read.end = Branch(read.offset(byte, -lineFeed), put.edge([to]), feed.edge());
  feed.add(StoreWord(to, feed.number(carriageReturn), .byte));
  feed.end = Jump(put.edge([feed.offset(to, 1)]));
  final place = put.parameters.single;
  put.add(StoreWord(place, byte, .byte));
  final (behind, free) = (put.offset(at, 1), put.offset(place, 1));
  put.end = Branch(
    put.add(UnsignedLessI64(free, limit)),
    next.edge([behind, free]),
    whole.edge(),
  );
  whole.end = Branch(
    whole.add(SubI64(end, behind)),
    look.edge(),
    last.edge([free]),
  );
  final following = look.add(LoadWord(behind, .byte));
  look.end = Branch(
    look.add(
      EqualI64(
        look.add(AndI64(following, look.number(0xc0))),
        look.number(0x80),
      ),
    ),
    next.edge([behind, free]),
    flush.edge(),
  );
  final size = flush.add(SubI64(free, buffer));
  final sent = _sendBytes(f, flush, buffer, size, .windows);
  sent.end = Jump(next.edge([behind, buffer]));
  final stop = last.parameters.single;
  final length = last.add(SubI64(stop, buffer));
  _endLine(last, stop, .windows);
  return _sendLine(f, last, buffer, length, .windows);
}
