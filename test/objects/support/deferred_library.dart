import '../deferred_imports.dart' show Other;

int value = 1;
const limit = 7;
int twice(int n) => 2 * n;
int Function(int) get function => twice;

class Item(final int n) {
  static int count = 0;
  static int next() => ++count;
}

/// The prefix of a deferred import has another one.
int loadLibrary() => 1;

class OtherItem extends Item implements Other {
  OtherItem() : super(6);
}
