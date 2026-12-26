import 'dart:typed_data';

void main() {
  _walks();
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

  for (final part in ['abcd\xe9', 'ab\u4e00\u{1f600}\xe9']) {
    final units = part.codeUnits;
    final view = Uint16List.sublistView(
      Uint16List.fromList([0x100, ...units, 0x100]),
      1,
      units.length + 1,
    );
    for (var start = 0; start <= units.length; start++) {
      for (var end = start; end <= units.length; end++) {
        final text = String.fromCharCodes(view, start, end);
        assert(text == part.substring(start, end));
      }
    }
  }
}

bool _throws<T extends Object>(void Function() body) {
  try {
    body();
  } on T {
    return true;
  }
  return false;
}

/// Loops over the units and runes of texts of one and two bytes a unit.
void _walks() {
  for (final (text, units, runes) in [
    ('', <int>[], <int>[]),
    ('a\xe9b', [0x61, 0xe9, 0x62], [0x61, 0xe9, 0x62]),
    (
      'a\u{1d11e}\ud834',
      [0x61, 0xd834, 0xdd1e, 0xd834],
      [0x61, 0x1d11e, 0xd834],
    ),
  ]) {
    var at = 0;
    for (final unit in text.codeUnits) {
      assert(unit == units[at++]);
    }
    assert(at == units.length);
    at = 0;
    for (final rune in text.runes) {
      assert(rune == runes[at++]);
    }
    assert(at == runes.length);
    final iterator = RuneIterator(text);
    while (iterator.moveNext()) {}
    assert(iterator.rawIndex == -1);
    while (iterator.movePrevious()) {
      assert(iterator.current == runes[--at]);
    }
    assert(at == 0);
  }
}
