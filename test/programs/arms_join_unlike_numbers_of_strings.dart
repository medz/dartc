// Both arms of a choice start with the same strings, but one joins more of
// them.

String longer(bool short, String a, String b, String c) =>
    short ? '$a$b' : '$a$b$c';

String shorter(bool long, String a, String b, String c) =>
    long ? '$a$b$c' : '$a$b';

(Object?, Object?) record(bool short, Object a, Object b, Object c) {
  final Record made = short ? (a, b) : (a, b, c);
  return switch (made) {
    (final x, final y) => (x, y),
    (final _, final y, final z) => (y, z),
    _ => (made, null),
  };
}

void main(List<String> arguments) {
  final yes = arguments.isEmpty;
  for (final choice in [yes, !yes]) {
    print(longer(choice, 'a', 'b', 'c'));
    print(shorter(choice, 'a', 'b', 'c'));
    print(record(choice, 'a', 'b', 'c'));
  }
}
