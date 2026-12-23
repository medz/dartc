// A loop that asks at the start of each trip which state the last one left
// does what the state says, whatever the ways back to it have in common.

/// Counts words, with the state at the end and the number of trips.
(int, int, int) words(List<int> text) {
  var state = 0, count = 0, trips = 0;
  for (var i = 0; i < text.length; i++) {
    if (state == 0) {
      if (text[i] != 32) {
        count++;
        state = 1;
      }
    } else if (text[i] == 32) {
      state = 0;
    }
    trips++;
  }
  return (count, state, trips);
}

/// Three states that share the end of the trip.
String cycle(int n) {
  final log = StringBuffer();
  var state = 0, sum = 0, half = 0.5;
  Object last = 'none';
  while (true) {
    int next;
    if (state == 0) {
      sum += 1;
      next = n.isEven ? 1 : 2;
    } else if (state == 1) {
      half *= 2;
      last = half;
      next = 2;
    } else {
      last = 'sum $sum';
      if (n == 0) break;
      next = 0;
    }
    n--;
    if (sum > 3) sum -= 2;
    if (n < 0) break;
    state = next;
  }
  log.write('$state $sum $half $last $n');
  return log.toString();
}

/// The state that ends the loop is told from the others by its order.
int turns(int limit) {
  var state = 3, k = 0, total = 0;
  while (state > 1) {
    k++;
    if (state == 3) {
      total += k;
      state = 2;
    } else if (k < limit) {
      total -= 1;
      state = 3;
    } else {
      state = 1;
    }
  }
  return 100 * total + k;
}

Iterable<int> pairs(int n) sync* {
  for (var i = 0; i < n; i++) {
    yield i;
    if (i.isOdd) continue;
    yield 10 * i;
  }
  yield -1;
}

Iterable<int> nested(int n) sync* {
  for (final a in pairs(n)) {
    if (a == 2) yield* pairs(2);
    yield a + 1;
  }
}

/// A word that a trip leaves as it is stays what earlier trips made it.
int lowered(List<int> units, int before) {
  var changed = before;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i], isLetter = unit >= 65 && unit < 91;
    if (isLetter) changed = i;
    units[i] = isLetter ? unit ^ 32 : unit;
  }
  return changed;
}

void main(List<String> arguments) {
  final units = [65, 97, 90, 91, 64];
  print((lowered(units, 8), lowered(units, 9), units));
  print('ABCDEFGHijk'.toLowerCase());
  final spaces = 1 + arguments.length;
  final text = [...'a bc'.codeUnits, ...List.filled(spaces, 32), 100, 32, 101];
  print(words(text));
  print(words(const []));
  print(words([32, 97, 32]));
  for (var n = 0; n < 7; n++) {
    print(cycle(n + arguments.length));
  }
  print([for (var n = 0; n < 6; n++) turns(n)]);
  var sum = 0, count = 0;
  for (final value in pairs(5)) {
    count++;
    if (value > sum) sum += value;
    if (value == 30) break;
  }
  print('$sum $count');
  print(nested(4).toList());
}
