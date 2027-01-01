/// Tests of numbers against both ends of a range, at and around the ends.
const _least = -0x8000000000000000, _greatest = 0x7fffffffffffffff;

@pragma('vm:never-inline')
String kind(int n) {
  if (n >= 0x30 && n <= 0x39) return 'digit';
  if (n < 0x41 || n > 0x5a) return n > -5 && n < 5 ? 'small' : 'other';
  return 'letter';
}

@pragma('vm:never-inline')
bool isFar(int n) => n < -0x4000000000000000 || 0x4000000000000000 <= n;

@pragma('vm:never-inline')
bool isEmpty(int n) => n > 9 && n < 3;

@pragma('vm:never-inline')
bool isIndex(int n, String text) => !(n < 0 || n >= text.length);

@pragma('vm:never-inline')
bool isBetween(int n, int first, int last) => n >= first && n < last;

/// Only the first test says that the end is not negative either.
@pragma('vm:never-inline')
bool isIn(int start, int end) {
  if (start <= end) {
    if (start >= 0 && start < end) return true;
  }
  return false;
}

/// The number that is tested is the one that the loop counts.
@pragma('vm:never-inline')
int back(int from, String text) {
  var i = from;
  while (i >= 0 && i < text.length) {
    i -= 2;
  }
  return i;
}

@pragma('vm:never-inline')
int digits(String text) {
  var n = 0;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit >= 0x30 && unit <= 0x39) n++;
  }
  return n;
}

void main(List<String> arguments) {
  final some = arguments.length;
  for (final n in [
    _least,
    _least + 0x30,
    -0x100000000 + 0x31,
    -6,
    -5,
    -4,
    0,
    4,
    5,
    0x2f,
    0x30,
    0x39,
    0x3a,
    0x40,
    0x41,
    0x5a,
    0x5b,
    0x100000031,
    _greatest,
  ]) {
    print(
      '$n: ${kind(n + some)} ${isFar(n + some)} ${isEmpty(n + some)} '
      '${isIndex(n + some, 'words')} ${isBetween(n + some, -5, 5)} '
      '${isBetween(n + some, 5, -5)}',
    );
  }
  for (final (start, end) in [(-5, -3), (-5, 3), (0, 0), (0, 1), (2, 1)]) {
    print(isIn(start + some, end + some));
  }
  print([back(3, 'words'), back(4, 'words'), back(9, 'words')]);
  print([digits('/0189:'), digits('é4\u{4e00}5\u{ff10}'), digits('')]);
}
