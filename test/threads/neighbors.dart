import 'dart:ffi';
import 'dart:typed_data';

import 'dartc:memory';
import 'dartc:thread';

const _length = 4096, _rounds = 3000;

/// Writes each odd byte and word and looks whether they stay, until the first
/// word says that it is enough. Counts in the second those that did not, and in
/// the third how often it has looked at all.
void _writeOdd(int at) {
  final done = Address(at), wrong = done + 8, looked = done + 16;
  final bytes = done + 64, words = bytes + _length;
  for (var round = 1; done.loadAcquireInt64() == 0; round++) {
    final value = round & 127;
    for (var i = 1; i < _length; i += 2) {
      (bytes + i).uint8 = value;
    }
    for (var i = 1; i < _length; i += 2) {
      if ((bytes + i).uint8 != value) wrong.fetchAddInt64(1);
    }
    for (var i = 8; i < _length; i += 16) {
      (words + i).int64 = value;
    }
    for (var i = 8; i < _length; i += 16) {
      if ((words + i).int64 != value) wrong.fetchAddInt64(1);
    }
    looked.storeReleaseInt64(round);
  }
}

void _check(String name, Address block, void Function(int round) write) {
  block.fill(64 + 2 * _length);
  final thread = Thread.start(_writeOdd, block.value);
  // The second time that the thread looked, this wrote all the while before.
  final looked = block + 16;
  for (
    var round = 0;
    round < _rounds || looked.loadAcquireInt64() < 2;
    round++
  ) {
    write(round);
  }
  block.storeReleaseInt64(1);
  thread.join();
  print('$name ${(block + 8).int64}');
}

/// A loop writes only what the source says, also where it works on many elements
/// at once: another thread can have those between.
void main() {
  final block = Address.allocate(64 + 2 * _length);
  final place = Pointer<Uint8>.fromAddress(block.value + 64);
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
  block.free();
}
