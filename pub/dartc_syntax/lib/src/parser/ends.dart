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
      final end = _endOf(_at - 1);
      if (end > start) return end;
    } on SyntaxFailure {
      // The token is there all the same.
    }
    try {
      _start(Tree()..clear(source), start, source.length);
    } on SyntaxFailure {
      // What is behind the token can close what is open before it.
    }
    return _tokens.length > 0 ? _endOf(0) : start + 1;
  }

  /// Where the token [at] ends.
  int _endOf(int at) {
    final kind = _tokens.kind(at), close = _tokens.closing(at);
    return switch (kind) {
      .endOfFile => _tokens.start(at),
      .stringHead when close == 0 => _tokens.start(at) + 1,
      .stringHead => _tokens.end(close),
      _ when kind.text != '' && !kind.isKeyword =>
        _tokens.start(at) + kind.text.length,
      _ => _tokens.end(at),
    };
  }
}

/// Tells that the node is there whose end is asked for.
final class const _Added() implements Exception;
