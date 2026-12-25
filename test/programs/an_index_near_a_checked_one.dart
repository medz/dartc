// Elements at fixed distances from a counter: the check of one can tell that
// another is inside. The first one that is not still throws, after the writes
// before it.
import 'dart:typed_data';

@pragma('vm:never-inline')
void _down(Uint32List words, int start, int end) {
  for (var i = start; i < end; i++) {
    words[i] = words[i - 2] + words[i - 7] * 3 + words[i - 5] + 1;
  }
}

@pragma('vm:never-inline')
void _up(List<int> words, int start, int end) {
  for (var i = start; i < end; i++) {
    words[i] = words[i + 1] + words[i + 4] - words[i + 2];
  }
}

@pragma('vm:never-inline')
void _least(List<int> words, int index) {
  words[1] = words[index - 9223372036854775807] + 1;
  words[2] = words[index + 1] + 2;
  words[0] = words[index] + 3;
}

@pragma('vm:never-inline')
void _once(List<int> words, int i) {
  words[i - 3] = 5;
  words[i - 4] = 6;
  words[i - 6] = 7;
  words[i] = 8;
}

/// Eight elements on each trip, which one check can cover.
@pragma('vm:never-inline')
int _eight(List<int> words, int start, int end) {
  var sum = 0;
  for (var i = start; i < end; i += 8) {
    sum = sum * 3 + words[i] + words[i + 1] + words[i + 2] + words[i + 3];
    sum = sum * 3 + words[i + 4] + words[i + 5] + words[i + 6] + words[i + 7];
  }
  return sum;
}

@pragma('vm:never-inline')
int _column(Uint32List words, int i) =>
    words[i] + words[i + 4] * 3 + words[i + 8] * 5 + words[i + 12] * 7;

/// What is written between two checks stays when the second one fails.
@pragma('vm:never-inline')
void _between(List<int> words, int i) {
  words[0] = words[i] + words[i + 1];
  words[0] = words[i + 2] + words[i + 3];
}

void _try(String name, List<int> words, void Function() body) {
  var how = 'ends';
  try {
    body();
  } on ArgumentError catch (e) {
    how = 'throws at ${e.invalidValue}';
  }
  print('$name $how $words');
}

void main() {
  const least = -9223372036854775808;
  for (final length in [0, 7, 8, 13, 16, 64]) {
    for (final start in [0, 1, 3, 8, -1, -8, least, 9223372036854775800]) {
      final words = Uint32List.fromList(List.generate(length, (i) => i * i));
      final list = List.generate(length, (i) => i * i), sums = [0];
      _try('eight $length $start', sums, () {
        sums[0] = _eight(list, start, 64);
      });
      _try('column $length $start', sums, () {
        sums[0] = _column(words, start);
      });
      _try('between $length $start', list, () => _between(list, start));
    }
  }
  for (final length in [0, 6, 9, 12]) {
    for (final start in [7, 6, 2, 0, -1, least, least + 3]) {
      final words = Uint32List.fromList(List.generate(length, (i) => i * i));
      _try('down $length $start', words, () => _down(words, start, start + 5));
      final list = List.generate(length, (i) => i * i);
      _try('up $length $start', list, () => _up(list, start, start + 5));
      final once = List.filled(length, 0);
      _try('once $length $start', once, () => _once(once, start));
    }
    final list = List.generate(length, (i) => i);
    for (final index in [least, least + 1, 9223372036854775807, 3]) {
      _try('least $length $index', list, () => _least(list, index));
    }
  }
}
