part of '../parser.dart';

/// Tells where something ends. No tree knows that, as only a report of what is
/// wrong asks for it.
extension Ends on Parser {
  /// Where what starts at [start] of [source] ends: the [node] that [parse]
  /// adds for the source in this [version] of the language, or the token.
  int endOf(
    Uint8List source,
    int start, {
    Node node = .none,
    LanguageVersion version = .latest,
  }) {
    try {
      if (!node.isNone) {
        parse(
          .until(node, () => throw const _Added()),
          source,
          version: version,
        );
      }
    } on _Added {
      final end = _endOf(source, _at - 1);
      if (end > start) return end;
    } on SyntaxFailure {
      // The token is there all the same.
    }
    try {
      _start(Tree()..clear(source), start, source.length);
      return _endOf(source, 0);
    } on SyntaxFailure {
      return start + 1;
    }
  }

  /// Where the token [at] ends.
  int _endOf(Uint8List source, int at) {
    final kind = _tokens.kind(at), start = _tokens.start(at);
    if (kind == .identifier) return _tokens.end(at);
    if (kind.text != '') return start + kind.text.length;
    var end = at + 1 < _tokens.length ? _tokens.start(at + 1) : start;
    while (end > start && source[end - 1] <= 0x20) {
      end--;
    }
    return end;
  }
}

/// Tells that the node is there whose end is asked for.
final class const _Added() implements Exception;
