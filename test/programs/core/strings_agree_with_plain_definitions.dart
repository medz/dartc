// Comparing, joining, searching and replacing strings of one and two bytes per
// code unit agree with plain definitions over code units, for many strings.
var seed = 7;
int next(int below) =>
    (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % below;

const alphabet = ['a', 'b', 'ab', 'é', 'ā', '\u{1F600}', '0', ''];

String word() =>
    [for (var i = next(12); i > 0; i--) alphabet[next(alphabet.length)]].join();

int compareUnits(String a, String b) {
  final count = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < count; i++) {
    final x = a.codeUnitAt(i), y = b.codeUnitAt(i);
    if (x != y) return x < y ? -1 : 1;
  }
  return a.length.compareTo(b.length);
}

bool sameUnits(String a, String b) => compareUnits(a, b) == 0;

int find(String text, String pattern, int start) {
  for (var i = start; i + pattern.length <= text.length; i++) {
    if (sameUnits(text.substring(i, i + pattern.length), pattern)) return i;
  }
  return -1;
}

void main() {
  var wrong = 0;
  for (var round = 0; round < 3000; round++) {
    final a = word(), b = word(), n = next(1 << 20) - (1 << 19);
    if (a.compareTo(b) != compareUnits(a, b)) wrong++;
    if ((a == b) != sameUnits(a, b) || (a == b && a.hashCode != b.hashCode)) {
      wrong++;
    }
    final joined = '$a$n$b';
    if (!sameUnits(joined, a + n.toString() + b)) wrong++;
    final start = next(a.length + 1);
    if (a.indexOf(b, start) != find(a, b, start)) wrong++;
    if (b.isNotEmpty &&
        !sameUnits(a.replaceAll(b, 'x$n'), a.split(b).join('x$n'))) {
      wrong++;
    }
  }
  print(wrong); // expect: 0
}
