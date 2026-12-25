import 'dart:typed_data';

/// Both counters move on by one.
int join(Uint8List to, int at, Uint8List from, Uint8List key) {
  var o = at;
  for (var i = 0; i < from.length; i++) {
    to[o++] = from[i] ^ key[i];
  }
  return o;
}

void words(Uint8List to, Uint32List from) {
  var o = 0;
  for (var i = 0; i < from.length; i++, o += 4) {
    final w = from[i];
    to[o] = w >> 24;
    to[o + 1] = w >> 16;
    to[o + 2] = w >> 8;
    to[o + 3] = w;
  }
}

void shifted(Uint8List to, int at, int n) {
  for (var i = 0; i < n; i++) {
    to[at + i] = to[i];
  }
}

/// Two ways lead into the loop.
int filled(Uint8List to, bool late) {
  int i;
  if (late) {
    i = 5;
  } else {
    to[0] = 9;
    i = 1;
  }
  for (; i < to.length; i++) {
    to[i] = to[i] ^ 3;
  }
  return i;
}

int digest(Uint8List list) {
  var h = 17;
  for (final b in list) {
    h = (h * 31 + b) & 0xffffffff;
  }
  return h;
}

String tried(void Function() run) {
  try {
    run();
    return 'done';
  } on RangeError {
    return 'range';
  }
}

void main() {
  for (final n in [0, 1, 7, 15, 16, 17, 40, 200]) {
    final from = Uint8List(n), key = Uint8List(n), to = Uint8List(n + 3);
    for (var i = 0; i < n; i++) {
      from[i] = i * 7;
      key[i] = i * 13 + 5;
    }
    print('$n ${join(to, 3, from, key)} ${digest(to)}');
    // What was written before the end stays.
    to.fillRange(0, to.length, 0);
    print('  ${tried(() => join(to, 9, from, key))} ${digest(to)}');
    to.fillRange(0, to.length, 0);
    print('  ${tried(() => join(to, -1, from, key))} ${digest(to)}');

    final numbers = Uint32List(n), bytes = Uint8List(4 * n);
    for (var i = 0; i < n; i++) {
      numbers[i] = i * 0x9e3779b1;
    }
    words(bytes, numbers);
    print('  ${digest(bytes)}');
    print('  ${tried(() => words(Uint8List(4 * n - 1 & -2), numbers))}');

    // Later trips read what earlier ones wrote.
    for (final at in [1, 5, 16, 17]) {
      final all = Uint8List(n + at)..fillRange(0, at, at);
      shifted(all, at, n);
      print('  $at ${digest(all)}');
    }
    final some = Uint8List(n + 6);
    print('  ${filled(some, true)} ${filled(some, false)} ${digest(some)}');
  }
}
