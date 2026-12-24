// A loop that asks on each trip for what no trip changes, or for a number that
// the last trip left, does what the answer says on every trip.

/// The elements are integers or doubles, and the sum is a double from the
/// first of these on.
num total(List<num> numbers, num start) {
  var sum = start;
  for (var i = 0; i < numbers.length; i++) {
    sum += numbers[i];
  }
  return sum;
}

num? highest(Object? value) {
  final numbers = value as List<num>?;
  if (numbers == null) return null;
  num? found;
  for (final number in numbers) {
    if (found == null || number > found) found = number;
  }
  return found;
}

/// The choice depends on what is there before both loops, before the inner one
/// and in it.
int weighed(List<List<int>> rows, bool twice, int limit) {
  var sum = 0;
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i], odd = i.isOdd;
    for (var j = 0; j < row.length; j++) {
      final by = twice ? 2 : (limit > 3 ? 3 : 1);
      final sign = odd && limit != 5 ? -1 : 1;
      final far = j > limit ? 10 : 0;
      sum += row[j] * by * sign + far;
    }
  }
  return sum;
}

/// Nothing is asked of a loop without a trip, and an error keeps its place.
int until(List<Object> values, bool strict) {
  var count = 0, mode = 0;
  try {
    for (var i = 0; ; i++) {
      final kind = strict ? 1 : 2;
      if (mode == 0) {
        count += (values[i] as int) * kind;
        if (count > 4) mode = 1;
      } else {
        count -= kind;
        if (count < 0) return -count;
        values[i];
      }
    }
  } on RangeError {
    return 1000 + count;
  } on TypeError {
    return 2000 + count;
  }
}

/// The list changes while the loop goes over it, and so does what it reads.
List<num> doubled(List<num> numbers) {
  for (var i = 0; i < numbers.length && numbers.length < 6; i++) {
    numbers.add(numbers[i] * 2);
  }
  return numbers;
}

void main(List<String> arguments) {
  final none = arguments.length;
  final whole = <int>[for (var i = 0; i < 5; i++) i + none];
  final halves = <double>[for (var i = 0; i < 5; i++) i / 2 + none];
  final mixed = <num>[1 + none, 0.5, 2, 4.5];
  for (final list in [whole, halves, mixed, <int>[], <double>[]]) {
    print((total(list, 1), total(list, 0.25), highest(list)));
  }
  print(highest(none == 0 ? null : whole));
  try {
    print(highest(none == 0 ? ['a'] : whole));
  } on TypeError {
    print('no numbers');
  }
  final rows = [
    [1, 2, 3],
    [4, 5],
    <int>[],
    [6],
  ];
  for (final twice in [true, false]) {
    print([
      for (final limit in [1, 4, 5]) weighed(rows, twice, limit),
    ]);
  }
  for (final strict in [true, false]) {
    print([
      until([1, 2, 3, 4, 5], strict),
      until([1, 'a'], strict),
      until([], strict),
      until([5, 'a', 'b', 'c', 'd', 'e', 'f', 'g'], strict),
    ]);
  }
  print(doubled(<int>[1 + none, 3]));
  print(doubled(<double>[1.5 + none]));
}
