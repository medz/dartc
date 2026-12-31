/// Classes with and without an equality of their own, by turns, so that their
/// tags form many ranges. Lists search all of them, among records and functions.

final class Plain0 {
  void act() {}
}

final class Equal0(final int value) {
  @override
  bool operator ==(Object other) => other is Equal0 && other.value == value;

  @override
  int get hashCode => value + 0;
}

final class Plain1 {
  void act() {}
}

final class Equal1(final int value) {
  @override
  bool operator ==(Object other) => other is Equal1 && other.value == value;

  @override
  int get hashCode => value + 1;
}

final class Plain2 {
  void act() {}
}

final class Equal2(final int value) {
  @override
  bool operator ==(Object other) => other is Equal2 && other.value == value;

  @override
  int get hashCode => value + 2;
}

final class Plain3 {
  void act() {}
}

final class Equal3(final int value) {
  @override
  bool operator ==(Object other) => other is Equal3 && other.value == value;

  @override
  int get hashCode => value + 3;
}

final class Plain4 {
  void act() {}
}

final class Equal4(final int value) {
  @override
  bool operator ==(Object other) => other is Equal4 && other.value == value;

  @override
  int get hashCode => value + 4;
}

final class Plain5 {
  void act() {}
}

final class Equal5(final int value) {
  @override
  bool operator ==(Object other) => other is Equal5 && other.value == value;

  @override
  int get hashCode => value + 5;
}

final class Plain6 {
  void act() {}
}

final class Equal6(final int value) {
  @override
  bool operator ==(Object other) => other is Equal6 && other.value == value;

  @override
  int get hashCode => value + 6;
}

final class Plain7 {
  void act() {}
}

final class Equal7(final int value) {
  @override
  bool operator ==(Object other) => other is Equal7 && other.value == value;

  @override
  int get hashCode => value + 7;
}

final class Plain8 {
  void act() {}
}

final class Equal8(final int value) {
  @override
  bool operator ==(Object other) => other is Equal8 && other.value == value;

  @override
  int get hashCode => value + 8;
}

final class Plain9 {
  void act() {}
}

final class Equal9(final int value) {
  @override
  bool operator ==(Object other) => other is Equal9 && other.value == value;

  @override
  int get hashCode => value + 9;
}

final class Plain10 {
  void act() {}
}

final class Equal10(final int value) {
  @override
  bool operator ==(Object other) => other is Equal10 && other.value == value;

  @override
  int get hashCode => value + 10;
}

final class Plain11 {
  void act() {}
}

final class Equal11(final int value) {
  @override
  bool operator ==(Object other) => other is Equal11 && other.value == value;

  @override
  int get hashCode => value + 11;
}

enum Color { red, green }

void main() {
  final objects = <Object?>[
    Plain0(),
    Equal0(0),
    Plain1(),
    Equal1(1),
    Plain2(),
    Equal2(2),
    Plain3(),
    Equal3(3),
    Plain4(),
    Equal4(4),
    Plain5(),
    Equal5(5),
    Plain6(),
    Equal6(6),
    Plain7(),
    Equal7(7),
    Plain8(),
    Equal8(8),
    Plain9(),
    Equal9(9),
    Plain10(),
    Equal10(10),
    Plain11(),
    Equal11(11),
    Color.red,
    null,
    true,
    7,
    0.5,
    'text',
    (1, 'a'),
    (x: 2),
    Plain0().act,
    main,
    #name,
    int,
  ];
  final equal = <Object?>[
    Plain0(),
    Equal0(0),
    Plain1(),
    Equal1(1),
    Plain2(),
    Equal2(2),
    Plain3(),
    Equal3(3),
    Plain4(),
    Equal4(4),
    Plain5(),
    Equal5(5),
    Plain6(),
    Equal6(6),
    Plain7(),
    Equal7(7),
    Plain8(),
    Equal8(8),
    Plain9(),
    Equal9(9),
    Plain10(),
    Equal10(10),
    Plain11(),
    Equal11(11),
    Color.red,
    null,
    true,
    7.0,
    0.5,
    'te${'xt'}',
    (1, 'a'),
    (x: 2),
    Plain0().act,
    main,
    #name,
    int,
  ];
  print([for (final o in objects) objects.indexOf(o)]);
  print([for (final o in equal) objects.indexOf(o)]);
  print([for (final (i, o) in objects.indexed) o == equal[i] ? 1 : 0]);
  print([for (final o in equal) objects.toSet().contains(o) ? 1 : 0]);
  print(objects.indexOf(Equal3(4)));
}
