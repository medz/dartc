// @dart=2.18
// Also before patterns, nothing comes after a switch that has a case for every
// value of an enum and returns in each.

enum Color { red, green, blue }

int all(Color color) {
  switch (color) {
    case Color.red:
      return 1;
    case Color.green:
    case Color.blue:
      return 2;
  }
}

int orNull(Color? color) {
  switch (color) {
    case Color.red:
      return 1;
    case Color.green:
      return 2;
    case Color.blue:
      return 3;
    case null:
      return 4;
  }
}

String some(Color color) {
  switch (color) {
    case Color.red:
      return 'red';
    case Color.green:
      break;
  }
  return 'other';
}

String text(Color color) {
  String name;
  switch (color) {
    case Color.red:
      name = 'red';
      break;
    case Color.green:
    case Color.blue:
      name = 'cold';
      break;
  }
  return name;
}

void main() {
  for (final color in Color.values) {
    print([all(color), orNull(color), some(color), text(color)]);
  }
  print(orNull(null));
}
