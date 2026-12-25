import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

/// The text of the string [node], or null if it has expressions in it.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9389-L9722)
String? stringOf(Tree tree, Node node) {
  switch (tree.kind(node)) {
    case .string:
      return _StringReader(tree.source, tree.start(node)).read();
    case .adjacentStrings:
      final texts = StringBuffer(), parts = tree.leftPlace(node);
      for (var i = 0; i < tree.count(parts); i++) {
        final text = stringOf(tree, tree.itemNode(parts, i));
        if (text == null) return null;
        texts.write(text);
      }
      return texts.toString();
    default:
      return null;
  }
}

/// The texts of the interpolation [node] around the expressions in it.
List<String> textsAround(Tree tree, Node node) {
  final parts = tree.leftPlace(node);
  final reader = _StringReader(tree.source, tree.start(node))..begin();
  final texts = [reader.readPart()];
  for (var i = 2; i < tree.count(parts); i += 2) {
    reader.goBehind(tree.item(parts, i));
    texts.add(reader.readPart());
  }
  return texts;
}

final class _StringReader(final Uint8List _source, int start) {
  int _at = start;
  bool _isRaw = false, _isLong = false;
  int _quote = 0;

  static const _backslash = 0x5c;

  String read() {
    begin();
    return readPart();
  }

  /// Steps over the quotes at the start.
  void begin() {
    _isRaw = _source[_at] == 0x72;
    if (_isRaw) _at++;
    _quote = _source[_at];
    _isLong = _source[_at + 1] == _quote && _source[_at + 2] == _quote;
    _at += _isLong ? 3 : 1;
    if (_isLong) _skipFirstLine();
  }

  /// Goes to the text behind an expression, which ends at [place].
  void goBehind(int place) => _at = place;

  /// Reads up to the end or to an expression.
  String readPart() {
    final text = StringBuffer();
    var from = _at;
    void take() => text.write(utf8.decode(_source.sublist(from, _at)));

    while (!_isEnd) {
      final byte = _source[_at];
      if (byte == 0x24 && !_isRaw) break;
      if (byte == _backslash && !_isRaw) {
        take();
        _at++;
        text.writeCharCode(_escape());
        from = _at;
      } else if (byte == 0x0d) {
        take();
        text.write('\n');
        _at += _source[_at + 1] == 0x0a ? 2 : 1;
        from = _at;
      } else {
        _at++;
      }
    }
    take();
    return text.toString();
  }

  bool get _isEnd =>
      _source[_at] == _quote &&
      (!_isLong || _source[_at + 1] == _quote && _source[_at + 2] == _quote);

  /// A first line of nothing but white space is none of the text.
  void _skipFirstLine() {
    var at = _at;
    while (true) {
      switch (_source[at]) {
        case 0x20 || 0x09:
          at++;
        case _backslash:
          final next = _source[at + 1];
          if (next != 0x20 && next != 0x09 && next != 0x0a && next != 0x0d) {
            return;
          }
          at++;
        case 0x0d:
          _at = at + (_source[at + 1] == 0x0a ? 2 : 1);
          return;
        case 0x0a:
          _at = at + 1;
          return;
        default:
          return;
      }
    }
  }

  int _escape() {
    final byte = _source[_at++];
    switch (byte) {
      case 0x6e:
        return 0x0a;
      case 0x72:
        return 0x0d;
      case 0x66:
        return 0x0c;
      case 0x62:
        return 0x08;
      case 0x74:
        return 0x09;
      case 0x76:
        return 0x0b;
      case 0x78:
        return _hex(2);
      case 0x75 when _source[_at] == 0x7b:
        final from = ++_at;
        while (_source[_at] != 0x7d) {
          _at++;
        }
        return int.parse(String.fromCharCodes(_source, from, _at++), radix: 16);
      case 0x75:
        return _hex(4);
      case < 0x80:
        return byte;
      default:
        // The character is more than one byte.
        var end = _at;
        while (_source[end] & 0xc0 == 0x80) {
          end++;
        }
        final text = utf8.decode(_source.sublist(_at - 1, end));
        _at = end;
        return text.runes.first;
    }
  }

  int _hex(int count) =>
      int.parse(String.fromCharCodes(_source, _at, _at += count), radix: 16);
}
