// A constructor of an extension type is a constant like that of a class. When
// the program runs, its type is that of a function with what the types
// represent.

extension type const Meters(int value) {
  const Meters.double(int value) : this(value * 2);
  factory Meters.read(String text) => Meters(text.length);
}

extension type const Box<T>(List<T> values) {
  const Box.of(T first, List<T> rest) : this(rest);
}

const meters = Meters.new, twice = Meters.double, read = Meters.read;
const box = Box<int>.new, open = Box.new, of = Box<String>.of;
const Object any = Meters.new;
const both = [Meters.new, Meters.double];
const same = identical(Meters.new, Meters.new);
const other = identical(Meters.new, Meters.double);
const sameBox = identical(Box<int>.new, Box<int>.new);
const otherBox = identical(Box<int>.new, Box<String>.new);

final class Maker {
  final Meters Function(int) make;
  const Maker([this.make = Meters.new]);
}

void main() {
  print([meters(1), twice(2), read('abc')]);
  print([
    box([1]),
    open<int>([2]),
    of('a', ['b']),
  ]);
  print([any is int Function(int), any is String Function(int)]);
  print([for (final make in both) make(5)]);
  print([same, other, sameBox, otherBox]);
  print([const Maker().make(7), const Maker(Meters.double).make(7)]);
}
