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
  final end = start.sum(data, start.read(text, 0));
  final limit = start.offset(buffer, full);
  final next = f.block(2), read = f.block(), feed = f.block();
  final put = f.block(1), whole = f.block(), flush = f.block();
  final look = f.block(), last = f.block(1);
  start.jump(next, [data, buffer]);
  final [at, to] = next.parameters;
  next.fork(next.minus(end, at), read.edge(), last.edge([to]));
  const carriageReturn = 13, lineFeed = 10;
  final byte = read.load(at, .byte);
  read.fork(read.offset(byte, -lineFeed), put.edge([to]), feed.edge());
  feed.store(to, feed.number(carriageReturn), .byte);
  feed.jump(put, [feed.offset(to, 1)]);
  final place = put.parameters.single;
  put.store(place, byte, .byte);
  final (behind, free) = (put.offset(at, 1), put.offset(place, 1));
  put.fork(put.below(free, limit), next.edge([behind, free]), whole.edge());
  whole.fork(whole.minus(end, behind), look.edge(), last.edge([free]));
  final following = look.load(behind, .byte);
  look.fork(
    look.equal(look.both(following, look.number(0xc0)), look.number(0x80)),
    next.edge([behind, free]),
    flush.edge(),
  );
  final size = flush.minus(free, buffer);
  final sent = _sendBytes(f, flush, buffer, size, .windows);
  sent.jump(next, [behind, buffer]);
  final stop = last.parameters.single;
  final length = last.minus(stop, buffer);
  _endLine(last, stop, .windows);
  return _sendLine(f, last, buffer, length, .windows);
}
