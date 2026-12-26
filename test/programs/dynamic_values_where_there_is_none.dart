/// What an assignment that only happens to null gives for a dynamic value.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1557-L1559)
library;

// ignore_for_file: invalid_assignment, return_of_invalid_type

dynamic made(bool isList) => isList ? <int>[1, 2] : 'text';

void main() {
  List<int>? list;
  List<int> kept() => list ??= made(true);
  print(kept());
  print(identical(kept(), list));
  list = null;
  final length = (list ??= made(true)).length;
  print(length);
  list = null;
  try {
    list ??= made(false);
  } on TypeError {
    print('thrown');
  }
}
