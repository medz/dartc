final class Pair(final int value, final Pair? next);

int shift(int value, int count) {
  try {
    return value << count;
  } on RangeError {
    return -1;
  }
}

bool gate(int value) => value == 3;

int select(int x, int y) => (x < 0 || gate(x)) && gate(y) ? x : y;

int observed(int value) {
  print(value);
  return Pair(value, null).value;
}

void main() {
  final kept = Pair(9, Pair(11, null));
  print(select(-2, 3));
  print(select(1, 3));
  print(select(3, 5));
  final skip = kept.value == 9 || gate(observed(1));
  if (skip && gate(observed(3))) {
    print('从${observed(2)}到${observed(4)}。');
  }
  print('${shift(3, 63)} ${shift(3, 64)} ${shift(5, -1)}');
  final next = kept.next;
  if (next != null) print(next.value + kept.value);
}
