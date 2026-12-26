// A loop checks before it starts how far its indices are in range. The trip
// that goes beyond that still throws where it should, with what the trips
// before it and its own first part did.
import 'dart:typed_data';

@pragma('vm:never-inline')
int _sum(List<int> words, int start, int end) {
  var sum = 0;
  for (var i = start; i < end; i++) {
    sum = sum * 3 + words[i];
  }
  return sum;
}

@pragma('vm:never-inline')
int _included(List<int> words, int end) {
  var sum = 0;
  for (var i = 0; i <= end; i++) {
    sum = sum * 3 + words[i];
  }
  return sum;
}

@pragma('vm:never-inline')
void _copy(List<int> to, List<int> from, int at, int count) {
  for (var i = 0; i < count; i++) {
    to[at + i] = from[i] + 1;
  }
}

/// The second list can end first, after the first one has been read.
@pragma('vm:never-inline')
int _both(List<int> a, List<int> b, int count) {
  var sum = 0;
  for (var i = 0; i < count; i += 2) {
    sum += a[i + 1] * b[i];
  }
  return sum;
}

/// A trip writes before it reads what can be out of range.
@pragma('vm:never-inline')
void _writes(List<int> words, int count) {
  for (var i = 0; i < count; i++) {
    words[i] = 100 + i;
    words[i] += words[i + 2];
  }
}

/// The limit changes on the way, and the end can be reached from inside.
@pragma('vm:never-inline')
int _leaves(List<int> words, int end) {
  var sum = 0;
  for (var i = 0; i < end; i++) {
    final word = words[i];
    if (word == 49) return -sum;
    if (word == 25) end += 3;
    sum += word;
  }
  return sum;
}

/// Where the error is caught, the counter and the sum are those of the trip.
@pragma('vm:never-inline')
String _caught(List<int> words, int end) {
  var i = 0, sum = 0;
  try {
    for (; i < end; i++) {
      sum += words[i];
    }
  } on RangeError catch (e) {
    return 'at $i with $sum: ${e.invalidValue}';
  }
  return 'ends with $i and $sum';
}

void _try(String name, Object? Function() body) {
  try {
    print('$name ${body()}');
  } on RangeError catch (e) {
    print('$name throws at ${e.invalidValue}');
  }
}

void main() {
  const least = -9223372036854775808, most = 9223372036854775807;
  for (final length in [0, 1, 5, 8, 9]) {
    final list = List.generate(length, (i) => i * i);
    final words = Uint8List.fromList(list);
    for (final end in [least, -1, 0, 1, 4, 5, 8, 9, 10, most]) {
      _try('sum $length $end', () => _sum(list, 0, end));
      _try('sum from 3 $length $end', () => _sum(words, 3, end));
      _try('sum from -1 $length $end', () => _sum(words, -1, end));
      _try('included $length $end', () => _included(words, end));
      _try('both $length $end', () => _both(list, words, end));
      _try('leaves $length $end', () => _leaves(list, end));
      _try('caught $length $end', () => _caught(words, end));
      final written = [...list];
      _try('writes $length $end', () {
        _writes(written, end);
        return 'ends';
      });
      print(written);
      for (final at in [0, 2, -1, most]) {
        final to = Uint8List(6);
        _try('copy $length $end $at', () {
          _copy(to, list, at, end);
          return 'ends';
        });
        print(to);
      }
    }
  }
}
