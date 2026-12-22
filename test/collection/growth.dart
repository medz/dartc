/// Growing storage keeps the old storage in a register across an allocation.
/// No other function here keeps a reference in that register.
final class Scale(final int factor);

int position(int i, int length) => i < length ? i : 1;

int grown(Object? start, List<String> names, List<String> marks) {
  start = Scale(5);
  final list = <int>[40, 7];
  final first = list[position(0, list.length)];
  for (var i = 0; i < 4; i++) {
    for (var j = 4; j > 0; j--) {
      if (list.length < 50) list.add(list[position(64, list.length)]);
    }
  }
  return first + list[position(first, list.length)] + list.length;
}

void main() {
  try {
    print(grown(-1, <String>['p', 'qq'], <String>['p', 'qq']));
  } on int catch (e) {
    print(e);
  }
}
