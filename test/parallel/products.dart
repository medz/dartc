import 'serial.dart' show count;

final class Box(final int value);

Box box(int n) => Box(n);

int read(int n) => box(count(n, 1)).value;

int inspect(Box object) => object.value;

// No call keeps the object, so it is only its field here too.
int throughCall(int n) => inspect(box(count(n, 1)));

void main(List<String> args) {
  final n = args.length == 1 ? 60000000 : 1000000;
  print(read(n) + throughCall(n));
}
