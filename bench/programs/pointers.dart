import 'dart:ffi';

// ignore: use_primary_constructors
final class Node extends Struct {
  external Pointer<Node> next;
  @Int64()
  external int key;
}

// ignore: use_primary_constructors
final class Leaf extends Struct {
  @Int64()
  external int key;
}

int sum = 0;

void repeat(void Function() body) {
  for (var i = 0; i < 4000; i++) {
    body();
  }
}

/// Adds the addresses in a list of pointers. The program has several types of
/// pointers and structs in collections, which share the code of these.
void main() {
  late Pointer<Node> last;
  repeat(() {
    last = Pointer.fromAddress(sum);
  });
  final leaves = [
    for (var i = 0; i < 1000; i++) Struct.create<Leaf>()..key = i,
  ];
  final byKey = <int, Leaf>{for (final leaf in leaves) leaf.key: leaf};
  final first = Pointer<Leaf>.fromAddress(4096);
  final pointers = [for (var i = 0; i < 1000; i++) first + byKey[i]!.key];
  repeat(() {
    for (final pointer in pointers) {
      sum += (pointer + 1).address;
    }
  });
  print(sum + last.address);
}
