// The classes that apply a mixin run its code, whatever their own types say.
abstract class Store<V> {
  String clear();
}

class Open<V> implements Store<V> {
  @override
  String clear() => 'Open<$V>';
}

mixin Fixed<V> implements Store<V> {
  @override
  String clear() => 'Fixed<$V>';
}

class View<V> with Fixed<V>;

class Copy<V> extends Open<V> with Fixed<V>;

void main() {
  final stores = <Store<String>>[View(), Open(), Copy()];
  for (final store in stores) {
    final clear = store.clear;
    print(clear());
  }
}
