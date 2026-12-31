part of 'runtime.dart';

/// Where the value that is thrown is until its handler has read it.
external int caughtObject();

/// Goes on where a throw got to code that the table it was looked for in does
/// not have. That ends the program, or looks in the table of a module.
external Found strayThrow(int object, int frame, int address);

/// The address of the handler, its frame record and zero. Or where a frame on
/// the way has saved registers, its record and those registers by bit. The caller
/// loads them and goes on from the next frame.
typedef Found = (int, int, int);

/// The unit of code that tells calls from each other, by its bits, and the mark
/// after a call that has a handler, as `arm64CatchMark` and `x64CatchMark` have
/// it.
int get _unitBits => isArm64 ? 2 : 1;
int get _markMask => isArm64 ? 0xff00001f : 0xffffff;
int get _markBits => isArm64 ? 0x1000001f : 0x051f0f;

/// The handler that the mark in the [code] at [address] names.
int _handlerOf(int code, int address) => isArm64
    ? address + (code << 40 >> 43) - 3
    : address + (code << 8 >> 32) + 7;

/// How many bytes from [at] on the first of eight ends is that is not before the
/// [unit] of a call in each byte.
int _reached(int at, int unit) =>
    trailingZeros(loadInt64(at) - unit & 0x0101010101010101 << 7) >>> 3;

/// The units of a call in its part of the code, in each byte.
int _inEach(int call) => (call >>> _unitBits & 127) * 0x0101010101010101;

/// What the exit with [number] in [table] tells of [frame].
Found _leave(int frame, int table, int number) {
  final exit = table + loadUint32(table + 12) + number * 8 - 8;
  return (frame - loadUint32(exit + 4), frame, loadUint32(exit));
}

/// Finds the handler for a call that threw. It returns to [returning], where
/// [record] is the frame record. Goes outwards from there by the [table] of
/// the code that starts at [text]. See the `UnwindTable` that makes those.
Found searchHandler(int returning, int record, int table, int text) {
  final first = text + 1, length = loadUint32(table);
  final starts = table + loadUint32(table + 4);
  final numbers = table + loadUint32(table + 8);
  var address = returning, frame = record;
  while (true) {
    // The last byte of the call tells its place, as a function can end in it.
    final call = address - first;
    if (call < 0 || call >= length) {
      return strayThrow(loadInt64(caughtObject()), frame, address);
    }
    final code = loadInt64(address);
    if (code & _markMask == _markBits) {
      return (_handlerOf(code, address), frame, 0);
    }
    final start = starts + (call >>> _unitBits + 7) * 2;
    final next = loadUint16(start + 2), unit = _inEach(call);
    var at = loadUint16(start), range = 0;
    do {
      final found = at + _reached(table + at, unit);
      range = found < next ? found : next;
      at += 8;
    } while (range == at);
    final number = loadUint8(numbers + range - unwindHeader);
    if (number != 0) return _leave(frame, table, number);
    address = loadInt64(frame + 8);
    frame = loadInt64(frame);
  }
}

/// [searchHandler] for the wider numbers in the table of a large program.
Found searchLarge(int returning, int record, int table, int text) {
  final first = text + 1, length = loadUint32(table);
  final starts = table + loadUint32(table + 4);
  final numbers = table + loadUint32(table + 8);
  var address = returning, frame = record;
  while (true) {
    final call = address - first;
    if (call < 0 || call >= length) {
      return strayThrow(loadInt64(caughtObject()), frame, address);
    }
    final code = loadInt64(address);
    if (code & _markMask == _markBits) {
      return (_handlerOf(code, address), frame, 0);
    }
    final start = starts + (call >>> _unitBits + 7) * 4;
    final next = loadUint32(start + 4), unit = _inEach(call);
    var at = loadUint32(start), range = 0;
    do {
      final found = at + _reached(table + at, unit);
      range = found < next ? found : next;
      at += 8;
    } while (range == at);
    final number = loadUint16(numbers + (range - unwindHeader) * 2);
    if (number != 0) return _leave(frame, table, number);
    address = loadInt64(frame + 8);
    frame = loadInt64(frame);
  }
}
