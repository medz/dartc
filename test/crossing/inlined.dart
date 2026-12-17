// The loop sees First through the direct constructor. The inlined
// constructor in make also stores a Second in the same field.
abstract class Item() {
  int read();
}

final class First(final int n) extends Item {
  @override
  int read() => n + 11;
}

final class Second(final int n) extends Item {
  @override
  int read() => n + 22;
}

final class Holder(final Item value);

Holder make(Item item) => Holder(item);

void main(List<String> args) {
  final boxes = <Holder>[Holder(First(args.length)), make(Second(args.length))];
  for (final box in boxes) {
    print(box.value.read());
  }
}
