import 'dart:ffi';
import 'dart:typed_data';

import 'dartc:memory';
import 'dartc:thread';

const _length = 4096, _rounds = 3000;

/// Eight for what the thread tells, and the bytes and words that both write.
const _words = 8 + 2 * _length ~/ 8;

/// Writes each odd byte and word and looks whether they stay, until the first
/// word says that it is enough. Counts in the second those that did not, and in
/// the third how often it has looked at all.
void _writeOdd(int at) {
  final done = Pointer<Int64>.fromAddress(at),
      wrong = done + 1,
      looked = done + 2;
  final bytes = (done + 8).cast<Uint8>();
  final words = (bytes + _length).cast<Int64>();
  for (var round = 1; done.loadAcquire() == 0; round++) {
    final value = round & 127;
    for (var i = 1; i < _length; i += 2) {
      bytes[i] = value;
    }
    for (var i = 1; i < _length; i += 2) {
      if (bytes[i] != value) wrong.fetchAdd(1);
    }
    for (var i = 1; i < _length ~/ 8; i += 2) {
      words[i] = value;
    }
    for (var i = 1; i < _length ~/ 8; i += 2) {
      if (words[i] != value) wrong.fetchAdd(1);
    }
    looked.storeRelease(round);
  }
}

void _check(String name, Pointer<Int64> block, void Function(int round) write) {
  block.clear(_words);
  final thread = Thread.start(_writeOdd, block.address);
  // The second time that the thread looked, this wrote all the while before.
  final looked = block + 2;
  for (var round = 0; round < _rounds || looked.loadAcquire() < 2; round++) {
    write(round);
  }
  block.storeRelease(1);
  thread.join();
  print('$name ${block[1]}');
}

/// A loop writes only what the source says, also where it works on many elements
/// at once: another thread can have those between.
void main() {
  final block = memory<Int64>(_words);
  final place = (block + 8).cast<Uint8>();
  final bytes = place.asTypedList(_length);
  final words = (place + _length).cast<Int64>().asTypedList(_length ~/ 8);
  final halves = (place + _length).cast<Int32>().asTypedList(_length ~/ 4);
  final doubles = (place + _length).cast<Double>().asTypedList(_length ~/ 8);
  final isOwn = Uint8List.fromList([
    for (var i = 0; i < _length; i++) 1 - i % 2,
  ]);
  _check('chosen bytes', block, (round) {
    for (var i = 0; i < bytes.length; i++) {
      if (isOwn[i] != 0) bytes[i] = round;
    }
  });
  _check('added bytes', block, (round) {
    for (var i = 0; i < isOwn.length; i++) {
      if (isOwn[i] == 1) bytes[i] = bytes[i] + round;
    }
  });
  _check('chosen words', block, (round) {
    for (var i = 0; i < words.length; i++) {
      if (isOwn[i] != 0) words[i] = round;
    }
  });
  _check('every second', block, (round) {
    for (var i = 0; i < _length; i += 2) {
      bytes[i] = round;
    }
  });
  _check('few bytes', block, (round) {
    bytes[0] = round;
    bytes[2] = round;
    bytes[4] = round;
    bytes[6] = round;
    bytes[8] = round >> 8;
  });
  _check('large bytes', block, (_) {
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] > 200) bytes[i] = 200;
    }
  });
  _check('large words', block, (_) {
    for (var i = 0; i < words.length; i++) {
      if (words[i] > 200) words[i] = 200;
    }
  });
  _check('negative halves', block, (_) {
    for (var i = 0; i < halves.length; i++) {
      if (halves[i] < 0) halves[i] = 0;
    }
  });
  _check('large doubles', block, (_) {
    for (var i = 0; i < doubles.length; i++) {
      if (doubles[i] > 1e300) doubles[i] = 0;
    }
  });
  memory.free(block);
}
