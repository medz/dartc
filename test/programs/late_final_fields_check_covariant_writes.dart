// official: Dart 3.14.0 leaves out the check of the implicitly covariant write (#63).
class Box<T> {
  late final T value;
}

class CheckedBox<T> {
  covariant late final T value;
}

void main() {
  final narrow = Box<String>();
  Box<Object> wide = narrow;
  try {
    wide.value = 42;
  } on TypeError {
    print('TypeError');
  }
  wide.value = 'a';
  print(narrow.value);
  try {
    wide.value = 'b';
  } catch (_) {
    // A second write must fail and leave the original value intact.
    print(narrow.value);
  }
  final checked = CheckedBox<String>();
  CheckedBox<Object> checkedWide = checked;
  try {
    checkedWide.value = 42;
  } on TypeError {
    print('TypeError');
  }
}
