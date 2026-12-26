import 'dart:typed_data';

import 'failure.dart';
import 'token.dart';

/// The tokens of one source, in columns. Another [scan] fills the same columns
/// again, so the parser of many files needs one of them.
final class Tokens() {
  Uint8List _source = Uint8List(0);
  Uint8List _kinds = Uint8List(1 << 12);
  Uint32List _starts = Uint32List(1 << 12);
  Uint32List _pairs = Uint32List(1 << 12);
  int _length = 0;

  /// The number of tokens. The last one is [Token.endOfFile].
  int get length => _length;

  Token kind(int at) => Token.values[_kinds[at]];

  /// The place in the source where the token [at] starts, in bytes.
  int start(int at) => _starts[at];

  /// The token that closes the opening one [at], which is a bracket or
  /// [Token.stringHead].
  int closing(int at) => _pairs[at];

  /// The place in the source where the token [at] ends, in bytes, which is a
  /// word, a number or the end of a string.
  int end(int at) => _pairs[at];

  /// Reads the tokens of [source], which is UTF-8, from [start] to [end].
  /// [onLineComment] learns where each comment of one line is.
  void scan(
    Uint8List source, [
    int start = 0,
    int? end,
    void Function(int start, int end)? onLineComment,
  ]) {
    _source = source;
    _length = 0;
    _Scanner(this, start, end ?? source.length, onLineComment).run();
  }

  int _add(Token kind, int start) {
    final at = _length;
    if (at == _kinds.length) {
      _kinds = Uint8List(at * 2)..setRange(0, at, _kinds);
      _starts = Uint32List(at * 2)..setRange(0, at, _starts);
      _pairs = Uint32List(at * 2)..setRange(0, at, _pairs);
    }
    _kinds[at] = kind.index;
    _starts[at] = start;
    _length = at + 1;
    return at;
  }
}

/// How the text of a string goes on.
enum _Quote(final int unit, {final bool isLong = false}) {
  single(0x27),
  double(0x22),
  singleLong(0x27, isLong: true),
  doubleLong(0x22, isLong: true),
}

final class _Scanner(
  final Tokens _tokens,
  var int _at,
  final int _end,
  final void Function(int start, int end)? _onLineComment,
) {
  this : _source = _tokens._source;

  final Uint8List _source;

  /// The tokens that opened what is not closed yet.
  final _open = <int>[];

  /// The strings around, whose interpolated expressions are in braces.
  final _strings = <({_Quote quote, int head, int brace})>[];

  /// The byte [ahead] of this place, or 0 behind the end.
  int _peek([int ahead = 0]) => _at + ahead < _end ? _source[_at + ahead] : 0;

  void run() {
    if (_at == 0) _skipHeader();
    while (true) {
      _skipBlank();
      if (_at >= _end) break;
      _token();
    }
    if (_open.isNotEmpty) _failOpen();
    _tokens._add(.endOfFile, _end);
  }

  void _skipHeader() {
    if (_peek() == 0xef && _peek(1) == 0xbb && _peek(2) == 0xbf) _at = 3;
    if (_peek() == 0x23 && _peek(1) == 0x21) _skipLine();
  }

  void _skipLine() {
    while (_at < _end && _source[_at] != 0x0a && _source[_at] != 0x0d) {
      _at++;
    }
  }

  void _skipBlank() {
    while (_at < _end) {
      switch (_source[_at]) {
        case 0x20 || 0x0a || 0x0d || 0x09:
          _at++;
        case 0x2f when _peek(1) == 0x2f:
          final start = _at;
          _skipLine();
          _onLineComment?.call(start, _at);
        case 0x2f when _peek(1) == 0x2a:
          _skipComment();
        default:
          return;
      }
    }
  }

  /// Comments in comments have ends of their own.
  void _skipComment() {
    final start = _at;
    var depth = 0;
    do {
      if (_at >= _end) throw SyntaxFailure(start, 'comment is never closed');
      if (_peek() == 0x2f && _peek(1) == 0x2a) {
        depth++;
        _at += 2;
      } else if (_peek() == 0x2a && _peek(1) == 0x2f) {
        depth--;
        _at += 2;
      } else {
        _at++;
      }
    } while (depth > 0);
  }

  void _token() {
    final unit = _source[_at], start = _at;
    if (unit == 0x72 && (_peek(1) == 0x27 || _peek(1) == 0x22)) {
      _at++;
      return _rawString(start);
    }
    if (_isNameStart(unit)) {
      _skipName();
      _whole(_wordAt(_source, start, _at), start);
    } else if (_isDigit(unit) || unit == 0x2e && _isDigit(_peek(1))) {
      _number();
    } else if (unit == 0x27 || unit == 0x22) {
      final quote = _quote();
      _text(quote, .string, start);
    } else {
      _operator(unit);
    }
  }

  /// Adds the word, the number or the end of a string from [start] to this
  /// place.
  int _whole(Token kind, int start) {
    final at = _tokens._add(kind, start);
    _tokens._pairs[at] = _at;
    return at;
  }

  void _skipName() {
    while (_at < _end && _isNamePart(_source[_at])) {
      _at++;
    }
  }

  void _digits() {
    final start = _at;
    while (_isDigit(_peek()) || _peek() == 0x5f) {
      _at++;
    }
    if (_source[_at - 1] == 0x5f && _at > start) _fail('expected a digit');
  }

  Never _fail(String message, [int? at]) =>
      throw SyntaxFailure(at ?? _at, message);

  Never _failOpen() {
    final open = _open.last;
    _fail("'${_tokens.kind(open).text}' is never closed", _tokens.start(open));
  }

  void _number() {
    final start = _at;
    var kind = Token.integer;
    if (_peek() == 0x30 && (_peek(1) | 0x20) == 0x78) {
      _at += 2;
      final first = _at;
      while (_isHexadecimal(_peek()) || _peek() == 0x5f && _at > first) {
        _at++;
      }
      if (_at == first || _source[_at - 1] == 0x5f) {
        _fail('expected a hexadecimal digit');
      }
      _whole(.hexadecimal, start);
      return;
    }
    _digits();
    if (_peek() == 0x2e && _isDigit(_peek(1))) {
      kind = .floating;
      _at++;
      _digits();
    }
    if (_peek() | 0x20 == 0x65) {
      final sign = _peek(1) == 0x2b || _peek(1) == 0x2d ? 1 : 0;
      if (_isDigit(_peek(1 + sign))) {
        kind = .floating;
        _at += 1 + sign;
        _digits();
      } else {
        _fail('expected a digit in the exponent', _at + 1 + sign);
      }
    }
    if (_isNameStart(_peek())) _fail('expected a space after the number');
    _whole(kind, start);
  }

  /// Steps over the start of a string.
  _Quote _quote() {
    final unit = _peek();
    final isLong = _peek(1) == unit && _peek(2) == unit;
    _at += isLong ? 3 : 1;
    return unit == 0x27
        ? (isLong ? .singleLong : .single)
        : (isLong ? .doubleLong : .double);
  }

  /// Whether the string ends here, and steps over its end.
  bool _ends(_Quote quote) {
    if (_peek() != quote.unit) return false;
    if (!quote.isLong) {
      _at++;
      return true;
    }
    if (_peek(1) != quote.unit || _peek(2) != quote.unit) return false;
    _at += 3;
    return true;
  }

  void _checkLine(_Quote quote, int start) {
    if (_at >= _end ||
        !quote.isLong && (_source[_at] == 0x0a || _source[_at] == 0x0d)) {
      _fail('string is never closed', start);
    }
  }

  void _rawString(int start) {
    final quote = _quote();
    while (!_ends(quote)) {
      _checkLine(quote, start);
      _at++;
    }
    _whole(.string, start);
  }

  /// Steps over what a backslash in a string starts.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9592-L9672)
  void _escape() {
    final start = _at++, kind = _peek();
    // A line can not end here in a string of one line.
    if (kind == 0x0a || kind == 0x0d) return;
    _at++;
    final hasBraces = kind == 0x75 && _peek() == 0x7b;
    if (hasBraces) _at++;
    final count = hasBraces
        ? 6
        : switch (kind) {
            0x75 => 4,
            0x78 => 2,
            _ => 0,
          };
    var digits = 0, value = 0;
    while (digits < count && _isHexadecimal(_peek())) {
      final unit = _source[_at++];
      value = value * 16 + (_isDigit(unit) ? unit & 0xf : (unit & 0xf) + 9);
      digits++;
    }
    final isWhole = hasBraces
        ? digits > 0 && _peek() == 0x7d && value <= 0x10ffff
        : digits == count;
    if (!isWhole) _fail('invalid code point', start);
    if (hasBraces) _at++;
  }

  /// Reads text up to the end of the string or to an expression in braces. The
  /// token is a [whole] one unless an expression is in it.
  void _text(_Quote quote, Token whole, int start, [int head = -1]) {
    var kind = whole;
    while (!_ends(quote)) {
      _checkLine(quote, start);
      final unit = _source[_at];
      if (unit == 0x5c) {
        _escape();
      } else if (unit != 0x24) {
        _at++;
      } else {
        final token = _tokens._add(
          head < 0 ? .stringHead : .stringMiddle,
          start,
        );
        // Nothing closes it so far.
        _tokens._pairs[token] = 0;
        if (head < 0) head = token;
        kind = .stringTail;
        _at++;
        if (_peek() == 0x7b) {
          _strings.add((quote: quote, head: head, brace: _open.length));
          _open.add(token);
          _at++;
          return;
        }
        final name = _at;
        while (_peek() != 0x24 && _isNamePart(_peek())) {
          _at++;
        }
        final word = _wordAt(_source, name, _at);
        if (_at == name ||
            _isDigit(_source[name]) ||
            !word.isName && word != .thisWord) {
          _fail(r'expected a name or { after $', name);
        }
        _whole(word, name);
        start = _at;
      }
    }
    final token = _whole(kind, start);
    if (head >= 0) _tokens._pairs[head] = token;
  }

  void _push(Token kind) => _open.add(_tokens._add(kind, _at++));

  void _pop(Token kind, Token opening) {
    if (_open.isEmpty) _fail("'${kind.text}' closes nothing");
    final open = _open.last;
    if (_tokens.kind(open) != opening) {
      final isOpen = _open.any((other) => _tokens.kind(other) == opening);
      isOpen ? _failOpen() : _fail("'${kind.text}' closes nothing");
    }
    _open.removeLast();
    // The columns can be other ones once the token is added.
    final close = _tokens._add(kind, _at++);
    _tokens._pairs[open] = close;
  }

  void _closeBrace() {
    if (_strings.isNotEmpty && _strings.last.brace == _open.length - 1) {
      final (:quote, :head, brace: _) = _strings.removeLast();
      _open.removeLast();
      _at++;
      return _text(quote, .stringTail, _at, head);
    }
    _pop(.closeBrace, .openBrace);
  }

  void _operator(int unit) {
    switch (unit) {
      case 0x28:
        return _push(.openParen);
      case 0x29:
        return _pop(.closeParen, .openParen);
      case 0x5b:
        return _push(.openBracket);
      case 0x5d:
        return _pop(.closeBracket, .openBracket);
      case 0x7b:
        return _push(.openBrace);
      case 0x7d:
        return _closeBrace();
    }
    final kind = _operatorAt(unit);
    if (kind == null) _fail('unexpected character');
    _tokens._add(kind, _at);
    _at += kind.text.length;
  }

  /// [long] if [unit] follows, else [short].
  Token _with(int unit, Token long, Token short) =>
      _peek(1) == unit ? long : short;

  Token? _operatorAt(int unit) => switch (unit) {
    0x2c => .comma,
    0x3b => .semicolon,
    0x3a => .colon,
    0x2e when _peek(1) != 0x2e => .period,
    0x2e when _peek(2) != 0x2e => .cascade,
    0x2e => _peek(3) == 0x3f ? .nullSpread : .spread,
    0x3f => _questionAt(),
    0x21 => _with(0x3d, .notEqual, .not),
    0x3d => _peek(1) == 0x3e ? .arrow : _with(0x3d, .equal, .assign),
    0x2b => _peek(1) == 0x2b ? .increment : _with(0x3d, .plusAssign, .plus),
    0x2d => _peek(1) == 0x2d ? .decrement : _with(0x3d, .minusAssign, .minus),
    0x2a => _with(0x3d, .starAssign, .star),
    0x2f => _with(0x3d, .slashAssign, .slash),
    0x7e when _peek(1) == 0x2f => _peek(2) == 0x3d ? .divideAssign : .divide,
    0x7e => .tilde,
    0x25 => _with(0x3d, .percentAssign, .percent),
    0x26 => _peek(1) == 0x26 ? .both : _with(0x3d, .andAssign, .and),
    0x7c => _peek(1) == 0x7c ? .either : _with(0x3d, .orAssign, .or),
    0x5e => _with(0x3d, .xorAssign, .xor),
    0x3c when _peek(1) == 0x3c =>
      _peek(2) == 0x3d ? .shiftLeftAssign : .shiftLeft,
    0x3c => _with(0x3d, .lessEqual, .less),
    0x3e => .greater,
    0x40 => .at,
    0x23 => .hash,
    _ => null,
  };

  Token _questionAt() => switch (_peek(1)) {
    0x3f => _peek(2) == 0x3d ? .ifNullAssign : .ifNull,
    0x2e when _peek(2) == 0x2e => .nullCascade,
    // A number can follow the question mark of a conditional expression.
    0x2e when !_isDigit(_peek(2)) => .nullPeriod,
    _ => .question,
  };
}

bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

bool _isHexadecimal(int unit) =>
    _isDigit(unit) || (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x66;

bool _isNameStart(int unit) => _isNamePart(unit) && !_isDigit(unit);

/// Letters, digits, `_` and `$`, which are bits of the two halves of ASCII.
bool _isNamePart(int unit) =>
    unit < 0x80 &&
    (unit < 0x40 ? 0x3ff001000000000 : 0x7fffffe87fffffe) >> (unit & 0x3f) &
            1 !=
        0;

/// The words with a kind of their own by their [_wordHash]. Those with the same
/// one follow each other.
final List<Token?> _words = () {
  final words = List<Token?>.filled(1 << 9, null);
  for (final word in Token.values.where((t) => t.isKeyword && t.text != '')) {
    final text = word.text;
    var at = _wordHash(
      text.length,
      text.codeUnitAt(0),
      text.codeUnitAt(1),
      text.codeUnitAt(text.length - 1),
    );
    while (words[at] != null) {
      at = at + 1 & words.length - 1;
    }
    words[at] = word;
  }
  return words;
}();

int _wordHash(int length, int first, int second, int last) =>
    (length * 37 + first * 7 + second * 61 + last * 3) & (1 << 9) - 1;

/// The kind of the word from [start] to [end].
Token _wordAt(Uint8List source, int start, int end) {
  final length = end - start;
  if (length < 2 || length > 10) return .identifier;
  var at = _wordHash(length, source[start], source[start + 1], source[end - 1]);
  while (true) {
    final word = _words[at];
    if (word == null) return .identifier;
    final text = word.text;
    if (text.length == length) {
      var same = 0;
      while (same < length && text.codeUnitAt(same) == source[start + same]) {
        same++;
      }
      if (same == length) return word;
    }
    at = at + 1 & _words.length - 1;
  }
}
