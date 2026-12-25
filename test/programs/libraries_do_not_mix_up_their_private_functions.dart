// The compiler asks the libraries for functions by name. With dart:io, it took
// that of dart:io where it needed those of dart:core and dart:ffi.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

final class Node<T> {
  Node<List<T>> up() => Node<List<T>>();
}

@Native<Int Function(Pointer<Uint8>, Pointer<Uint8>, Size)>(
  symbol: 'memcmp',
  isLeaf: true,
)
external int _compare(Pointer<Uint8> a, Pointer<Uint8> b, int count);

Stream<int> _numbers() async* {
  yield 3;
  yield 4;
}

void main() async {
  final nodes = <Object>[Node<String>().up(), Node<int>().up().up()];
  for (final node in nodes) {
    print(node.runtimeType);
  }
  final a = Uint8List.fromList([1, 2, 3]), b = Uint8List.fromList([1, 2, 4]);
  print(_compare(a.address, b.address, 2));
  print(_compare(a.address, b.address, 3) < 0);
  print(await _numbers().toList());
  print(pid > 0);
}
