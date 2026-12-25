import 'dart:typed_data';

void main() {
  _fromCharCodes();
}

/// Text from bytes, which move as a block, holds what text from any other list
/// of the same numbers holds.
void _fromCharCodes() {
  // Every byte is the code unit of that number.
  final every = Uint8List.fromList([for (var i = 0; i < 256; i++) i]);
  final text = String.fromCharCodes(every);
  assert(text.length == 256 && text == String.fromCharCodes([...every]));
  for (var i = 0; i < 256; i++) {
    assert(text.codeUnitAt(i) == i);
  }

  final bytes = Uint8List.fromList('abcdef\xe9'.codeUnits);
  for (final list in [
    bytes,
    bytes.asUnmodifiableView(),
    // A view starts past the start of its bytes.
    Uint8List.sublistView(Uint8List.fromList([0, ...bytes, 0]), 1, 8),
  ]) {
    assert(String.fromCharCodes(list) == 'abcdef\xe9');
    assert(String.fromCharCodes(list, 2) == 'cdef\xe9');
    assert(String.fromCharCodes(list, 2, 4) == 'cd');
    assert(String.fromCharCodes(list, 5, 100) == 'f\xe9');
    assert(String.fromCharCodes(list, 7) == '');
    assert(String.fromCharCodes(list, 9, 12) == '');
    assert(String.fromCharCodes(list, 3, 3) == '');
    assert(_throws<RangeError>(() => String.fromCharCodes(list, -1)));
    assert(_throws<RangeError>(() => String.fromCharCodes(list, 3, 2)));
  }
  assert(String.fromCharCodes(Uint8List(0)) == '');
}

bool _throws<T extends Object>(void Function() body) {
  try {
    body();
  } on T {
    return true;
  }
  return false;
}
