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

final class _StringReader(final Uint8List _source, int start) {
  int _at = start;

  static const _backslash = 0x5c;

  String read() {
    final isRaw = _source[_at] == 0x72;
    if (isRaw) _at++;
    final quote = _source[_at];
    final isLong = _source[_at + 1] == quote && _source[_at + 2] == quote;
    _at += isLong ? 3 : 1;
    if (isLong) _skipFirstLine();
    final text = StringBuffer();
    var from = _at;
    void take() => text.write(utf8.decode(_source.sublist(from, _at)));

    while (!_isEnd(quote, isLong)) {
      final byte = _source[_at];
      if (byte == _backslash && !isRaw) {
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

  bool _isEnd(int quote, bool isLong) =>
      _source[_at] == quote &&
      (!isLong || _source[_at + 1] == quote && _source[_at + 2] == quote);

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
