import 'dart:typed_data';

/// The number of a name in a [Names]. Names are the same if their numbers are.
extension type const NameId(int index) {
  static const none = NameId(0);

  /// The name of the constructor that a program calls by its class alone.
  static const unnamed = NameId(1);
  static const type = NameId(2);
  static const negate = NameId(3);
  static const indexGet = NameId(4);
  static const indexSet = NameId(5);

  /// The name that declares nothing.
  static const wildcard = NameId(6);

  /// What a value is called by that is no function.
  static const call = NameId(7);

  /// The same text where it is a name as any other, in an older version of the
  /// language.
  static const underscore = NameId(8);

  static const _known = ['', 'new', 'type', 'unary-', '[]', '[]=', '_', 'call'];
}

/// The names in the sources of a program, each of them once.
final class Names() {
  this {
    for (final text in NameId._known) {
      add(text);
    }
    // Only its number is another one.
    _append(.fromList('_'.codeUnits), 0, 1);
  }

  /// The bytes of all names in a row, and where each of them starts there.
  Uint8List _bytes = Uint8List(1 << 14);
  Uint32List _starts = Uint32List(1 << 10);
  int _length = 0;

  /// The numbers of the names by their hashes, or -1.
  Int32List _table = Int32List(1 << 11)..fillRange(0, 1 << 11, -1);
  final _texts = <String?>[];

  int get length => _length;

  String text(NameId name) => _texts[name.index] ??= String.fromCharCodes(
    _bytes,
    _starts[name.index],
    _starts[name.index + 1],
  );

  /// Private names are those of one library.
  bool isPrivate(NameId name) {
    final start = _starts[name.index];
    return start < _starts[name.index + 1] && _bytes[start] == 0x5f;
  }

  /// Whether [name] is one that can be written behind a period.
  bool isWord(NameId name) {
    final first = _bytes[_starts[name.index]];
    return first == 0x24 || first == 0x5f || first | 0x20 >= 0x61;
  }

  NameId add(String text) {
    final bytes = Uint8List.fromList(text.codeUnits);
    return find(bytes, 0, bytes.length);
  }

  /// The number of the name in [source] from [start] to [end], which is a new
  /// one if the name was not found before.
  NameId find(Uint8List source, int start, int end) {
    var hash = 0;
    for (var i = start; i < end; i++) {
      hash = hash * 31 + source[i] & 0x3fffffff;
    }
    hash ^= hash >> 15;
    final mask = _table.length - 1;
    var at = hash & mask;
    while (true) {
      final name = _table[at];
      if (name < 0) break;
      if (_isSame(name, source, start, end)) return NameId(name);
      at = at + 1 & mask;
    }
    final name = _append(source, start, end);
    _table[at] = name;
    if (_length * 2 > _table.length) _spread();
    return NameId(name);
  }

  bool _isSame(int name, Uint8List source, int start, int end) {
    final from = _starts[name];
    if (_starts[name + 1] - from != end - start) return false;
    for (var i = start; i < end; i++) {
      if (_bytes[from + i - start] != source[i]) return false;
    }
    return true;
  }

  int _append(Uint8List source, int start, int end) {
    final name = _length++, from = _starts[name], to = from + end - start;
    while (to > _bytes.length) {
      _bytes = Uint8List(_bytes.length * 2)..setRange(0, from, _bytes);
    }
    if (_length == _starts.length) {
      _starts = Uint32List(_length * 2)..setRange(0, _length, _starts);
    }
    _bytes.setRange(from, to, source, start);
    _starts[_length] = to;
    _texts.add(null);
    return name;
  }

  void _spread() {
    final size = _table.length * 2;
    _table = Int32List(size)..fillRange(0, size, -1);
    for (var name = 0; name < _length; name++) {
      var hash = 0;
      for (var i = _starts[name]; i < _starts[name + 1]; i++) {
        hash = hash * 31 + _bytes[i] & 0x3fffffff;
      }
      hash ^= hash >> 15;
      var at = hash & size - 1;
      while (_table[at] >= 0) {
        at = at + 1 & size - 1;
      }
      _table[at] = name;
    }
  }
}
