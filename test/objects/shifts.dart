// A loop that moves the elements of a list by some places moves them at once
// where no program can tell.

final class Item(final int number) {
  String toString() => '$number';
}

void down(List<Object> list) {
  for (var i = 1; i < list.length; i++) {
    list[i - 1] = list[i];
  }
}

/// Gives the counter that ended the loop.
int up(List<int> list) {
  var i = list.length - 1;
  for (; i > 0; i--) {
    list[i] = list[i - 1];
  }
  return i;
}

void upTwo(List<Item> list) {
  for (var i = list.length - 3; i >= 0; i--) {
    list[i + 2] = list[i];
  }
}

/// Each trip reads what the one before it wrote.
void spread(List<int> list) {
  for (var i = 1; i < list.length; i++) {
    list[i] = list[i - 1];
  }
}

void between(List<int> list, int first, int end) {
  if (first > 0 && end <= list.length) {
    for (var i = first; i < end; i++) {
      list[i - 1] = list[i];
    }
  }
}

/// New objects come into an old list, whose move leaves them the only owner.
void renew(List<Item> list) {
  for (var round = 0; round < list.length; round++) {
    list[0] = Item(-round);
    upOne(list);
  }
}

void upOne(List<Item> list) {
  for (var i = list.length - 2; i >= 0; i--) {
    list[i + 1] = list[i];
  }
}

void main() {
  const most = 0x7fffffffffffffff;
  for (final length in [0, 1, 3, 12, 40]) {
    List<int> numbers() => [for (var i = 0; i < length; i++) i];
    List<Item> items() => [for (var i = 0; i < length; i++) Item(i)];

    final objects = <Object>[
      for (var i = 0; i < length; i++) i.isEven ? i : '$i',
    ];
    down(objects);
    print(objects);
    final list = numbers();
    print('${up(list)} $list');
    final two = items();
    upTwo(two);
    print(two);
    final zeros = numbers();
    spread(zeros);
    print(zeros.every((n) => n == 0));
    final part = numbers();
    between(part, 1, ~most);
    between(part, most, 5);
    between(part, most, ~most);
    between(part, 2, length - 1);
    print(part);
    final renewed = items();
    renew(renewed);
    print(renewed);
  }
}
