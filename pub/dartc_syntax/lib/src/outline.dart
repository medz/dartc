import 'dart:typed_data';

import 'scanner.dart';
import 'token.dart';

/// What each declaration of a source shows to others, by its name: all of its
/// text but the bodies of functions. A constructor keeps its body, since that
/// tells which of its parameters it changes.
Map<String, String> outlineOf(Uint8List source) {
  final tokens = Tokens()..scan(source);
  return (_Outline(source, tokens)..members(0, tokens.length - 1, '')).result;
}

final class _Outline(final Uint8List source, final Tokens tokens) {
  final result = <String, String>{};

  String text(int from, int to) => String.fromCharCodes(source, from, to);
  int after(int at) => switch (tokens.kind(at)) {
    .openBrace ||
    .openParen ||
    .openBracket ||
    .stringHead => tokens.closing(at) + 1,
    _ => at + 1,
  };

  /// The declarations from the token [at] up to [end], in the class [owner].
  void members(int at, int end, String owner) {
    while (at < end) {
      at = member(at, end, owner);
    }
  }

  /// The token behind the metadata that starts at [at].
  int behindMetadata(int at) {
    while (tokens.kind(at) == .at) {
      at += 2;
      while (tokens.kind(at) == .period) {
        at += 2;
      }
      var depth = 0;
      while (tokens.kind(at) == .less || depth > 0) {
        if (tokens.kind(at) == .less) depth++;
        if (tokens.kind(at) == .greater) depth--;
        at = after(at);
      }
      // Behind a space, this is the type of a record.
      if (tokens.kind(at) == .openParen &&
          tokens.start(at) == tokens.end(at - 1)) {
        at = after(at);
      }
    }
    return at;
  }

  /// The declaration from the token [start] on. Gives the one behind it.
  int member(int start, int end, String owner) {
    final first = behindMetadata(start);
    var at = first;
    String? name;
    var isClass = false, isSet = false, hasInitializers = false;
    int? body;
    scan:
    while (at < end) {
      switch (tokens.kind(at)) {
        case .semicolon:
          at++;
          break scan;
        case .assign when hasInitializers:
          at++;
        case .colon when owner.isNotEmpty && name != null:
          hasInitializers = true;
          at++;
        case .openBrace
            when hasInitializers && !_endsValue(tokens.kind(at - 1)):
          at = after(at);
        case .assign:
          name ??= _wordBefore(tokens, source, at, first);
          while (at < end && tokens.kind(at) != .semicolon) {
            at = after(at);
          }
          continue;
        case .arrow:
          name ??= _wordBefore(tokens, source, at, first);
          body = at;
          while (at < end && tokens.kind(at) != .semicolon) {
            at = after(at);
          }
          at++;
          break scan;
        case .openBrace when isClass && owner.isEmpty:
          final close = tokens.closing(at), own = name ?? '';
          final header = text(tokens.start(start), tokens.start(at));
          // Several extensions can have no name.
          result['$own{'] = '${result['$own{'] ?? ''}$header';
          members(at + 1, close, own.isEmpty ? '$first' : own);
          at = close + 1;
          name = null;
          body = -1;
          break scan;
        case .openBrace:
          name ??= _wordBefore(tokens, source, at, first);
          body = at;
          at = tokens.closing(at) + 1;
          break scan;
        case .classWord || .mixinWord || .enumWord || .extensionWord
            when owner.isEmpty && !isClass && name == null:
          isClass = true;
          at++;
        case .setWord:
          isSet = true;
          at++;
        case .operatorWord when name == null && _isSymbol(tokens, at + 1):
          final symbol = at + 1;
          do {
            at++;
          } while (tokens.kind(at) != .openParen);
          name = text(tokens.start(symbol), tokens.start(at)).trim();
        case .openParen:
          name ??= _wordBefore(tokens, source, at, first);
          at = after(at);
        case .identifier when isClass && name == null && !_isTypeWord(at):
          name = text(tokens.start(at), tokens.end(at));
          at++;
        default:
          at = after(at);
      }
    }
    if (body != -1) {
      name ??= _wordBefore(tokens, source, at - 1, first) ?? '';
      note(name, start, first, at, owner, body, isSet: isSet);
    }
    return at;
  }

  /// Whether the token [at] tells that an extension is a type.
  bool _isTypeWord(int at) =>
      tokens.kind(at - 1) == .extensionWord &&
      text(tokens.start(at), tokens.end(at)) == 'type' &&
      (tokens.kind(at + 1) == .constWord ||
          tokens.kind(at + 1).isName &&
              const {
                Token.openParen,
                Token.less,
                Token.period,
              }.contains(tokens.kind(at + 2)));

  /// Takes note of the declaration [name] from [start] up to the token [at]. It
  /// has metadata before [first].
  void note(
    String name,
    int start,
    int first,
    int at,
    String owner,
    int? body, {
    required bool isSet,
  }) {
    final isMade =
        owner.isNotEmpty &&
        (name == owner ||
            const {
              Token.newWord,
              Token.factoryWord,
              Token.thisWord,
            }.contains(tokens.kind(first)) ||
            _isNamed(tokens, source, first, at, owner));
    final end = body == null || isMade
        ? tokens.start(at - 1) + 1
        : tokens.start(body);
    final key = '$owner.$name${isSet ? '=' : ''}';
    final kind = body == null
        ? 'v'
        : isMade
        ? 'c'
        : 'f';
    result['$kind $key'] =
        '${result['$kind $key'] ?? ''}${text(tokens.start(start), end)}';
  }
}

/// Whether [kind] can end a value, so that a brace behind it starts a body.
bool _endsValue(Token kind) =>
    kind.isName ||
    const {
      Token.closeParen,
      Token.closeBracket,
      Token.closeBrace,
      Token.integer,
      Token.hexadecimal,
      Token.floating,
      Token.string,
      Token.stringTail,
      Token.nullWord,
      Token.trueWord,
      Token.falseWord,
      Token.thisWord,
      Token.not,
    }.contains(kind);

/// Whether the token [at] starts the name of an operator. What comes behind a
/// declaration that is called "operator" does not.
bool _isSymbol(Tokens tokens, int at) => switch (tokens.kind(at)) {
  .openParen ||
  .semicolon ||
  .comma ||
  .assign ||
  .arrow ||
  .openBrace ||
  .period => false,
  .less => tokens.kind(at + 1) == .openParen,
  final kind => !kind.isName,
};

/// Whether the declaration from the token [first] up to [end] starts as a named
/// constructor of [owner].
bool _isNamed(
  Tokens tokens,
  Uint8List source,
  int first,
  int end,
  String owner,
) {
  for (var i = first; i + 1 < end; i++) {
    final kind = tokens.kind(i);
    if (kind == .openParen || kind == .assign) return false;
    if (kind.isName && tokens.kind(i + 1) == .period) {
      return String.fromCharCodes(source, tokens.start(i), tokens.end(i)) ==
          owner;
    }
  }
  return false;
}

/// The word right before the token [at], behind type arguments or not.
String? _wordBefore(Tokens tokens, Uint8List source, int at, int first) {
  var depth = 0;
  for (var i = at - 1; i >= first; i--) {
    final kind = tokens.kind(i);
    if (kind == .greater) depth++;
    if (depth == 0 && kind.index >= Token.identifier.index) {
      final word = String.fromCharCodes(source, tokens.start(i), tokens.end(i));
      if (word != 'async' && word != 'sync') return word;
    }
    if (kind == .less) depth--;
  }
  return null;
}
