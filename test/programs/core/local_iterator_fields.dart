class Counter {
  int value;
  Counter(this.value);
}

int count(int seed, int n) {
  final c = Counter(seed);
  while (n > 0) {
    c.value += n--;
  }
  return c.value;
}

class Slot {
  int? value;
}

int fieldPaths(int mask) {
  final total = Counter(13);
  for (var i = 0; i < 8; i++) {
    final slot = Slot();
    if ((mask >> i).isOdd) slot.value = total.value;
    total.value = (slot.value ?? i) + i;
  }
  return total.value;
}

int listSum(int seed) {
  var result = seed;
  for (final n in [seed, seed + 1, seed + 2]) {
    result += n;
  }
  return result;
}

int chains(int seed) {
  var result = seed;
  for (final n in const [1, 2, 3].where((n) => n.isOdd).map((n) => n + seed)) {
    result += n;
  }
  return result;
}

class Published extends Counter {
  Published(super.value);
}

class HasIdentity extends Counter {
  HasIdentity(super.value);
}

bool observe(int seed) {
  final object = HasIdentity(seed);
  return identityHashCode(object) == identityHashCode(object);
}

int throughThrow(String text) {
  final counter = Counter(7);
  try {
    counter.value += int.parse(text);
  } on FormatException {
    counter.value += 9;
  }
  return counter.value;
}

Published? saved;
int effects = 0;

void publish(int seed) {
  final box = Published(seed);
  saved = box;
  final aliases = [box, saved];
  print(identical(aliases.first, aliases.last));
  box.value += 4;
  print(saved!.value);
}

int visit(int n) {
  effects = effects * 10 + n;
  return n;
}

void main() {
  print(count(1, 3)); // expect: 7
  for (var mask = 0; mask < 256; mask++) {
    var expected = 13;
    for (var i = 0; i < 8; i++) {
      expected = ((mask >> i).isOdd ? expected : i) + i;
    }
    if (fieldPaths(mask) != expected) throw StateError('mask $mask');
  }
  print(listSum(1)); // expect: 7
  print(chains(1)); // expect: 7
  final first = [
    1,
    2,
    3,
  ].where((n) => visit(n).isEven).map((n) => visit(n + 1)).first;
  print(first); // expect: 3
  print(effects); // expect: 123
  print(observe(2)); // expect: true
  print(throughThrow('5')); // expect: 12
  print(throughThrow('x')); // expect: 16
  publish(8);
  // expect: true
  // expect: 12
}
