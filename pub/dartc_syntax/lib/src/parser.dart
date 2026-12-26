import 'dart:typed_data';

import 'failure.dart';
import 'kind.dart';
import 'modifiers.dart';
import 'names.dart';
import 'scanner.dart';
import 'token.dart';
import 'tree.dart';
import 'version.dart';

part 'parser/arguments.dart';
part 'parser/bodies.dart';
part 'parser/classes.dart';
part 'parser/directives.dart';
part 'parser/elements.dart';
part 'parser/ends.dart';
part 'parser/expressions.dart';
part 'parser/fields.dart';
part 'parser/lookahead.dart';
part 'parser/members.dart';
part 'parser/operators.dart';
part 'parser/parameters.dart';
part 'parser/patterns.dart';
part 'parser/primaries.dart';
part 'parser/loops.dart';
part 'parser/statements.dart';
part 'parser/switches.dart';
part 'parser/types.dart';

/// Reads sources into trees, one after the other. It stops at the first token
/// that the grammar does not allow, with a [SyntaxFailure].
final class Parser(final Names _names) {
  final _tokens = Tokens();
  Tree _tree = Tree();

  /// Holds what is only read to see how the source goes on.
  final _trial = Tree();

  /// The token that is next, and its kind.
  int _at = 0;
  Token _kind = .endOfFile;

  /// The items of the lists that are being read.
  final _items = <int>[];

  bool _skipsBodies = false;
  LanguageVersion _version = .latest;

  /// Whether the body around is asynchronous, where `await` is no name, or a
  /// generator, where `yield` is none.
  bool _isAsync = false;
  bool _isGenerator = false;

  /// Whether a function can be here. In the initializers of a constructor and
  /// in the guards of a switch expression, `=>` and `{` belong to what is
  /// around, except inside of brackets.
  bool _allowsFunctions = true;

  /// Whether the pattern that is read declares all of its variables.
  bool _isDeclaring = false;

  /// The conditional expressions around whose colon is still to come.
  int _colons = 0;

  /// Reads a whole [source], which is UTF-8, into [tree]. It is in the given
  /// [version] of the language unless it asks for another one. With
  /// [skipsBodies], the bodies of its functions are read when they are asked
  /// for.
  Node parse(
    Tree tree,
    Uint8List source, {
    LanguageVersion version = .latest,
    bool skipsBodies = false,
  }) {
    _skipsBodies = skipsBodies;
    tree.clear(source, skipsBodies ? this : null);
    _start(tree, 0, source.length);
    _version = tree.version = .of(source, _place) ?? version;
    if (!_version.hasNullSafety) {
      _fail('language versions without null safety are not supported');
    }
    return _unit();
  }

  /// Reads the body of a function that [parse] skipped, which is from [start]
  /// to [end] of the source, into the same [tree].
  Node parseBody(Tree tree, int start, int end) {
    _skipsBodies = false;
    _start(tree, start, end);
    _version = tree.version;
    return _body(.member).body;
  }

  void _start(Tree tree, int start, int end) {
    _tree = tree;
    _items.clear();
    _isAsync = _isGenerator = false;
    _allowsFunctions = true;
    _colons = 0;
    _tokens.scan(tree.source, start, end);
    _goTo(0);
  }

  void _goTo(int at) {
    _at = at;
    _kind = _tokens.kind(at);
  }

  void _advance() => _goTo(_at + 1);

  /// Where the next token starts in the source.
  int get _place => _tokens.start(_at);

  Token _kindAt(int at) => at < _tokens.length ? _tokens.kind(at) : .endOfFile;

  Token _ahead([int count = 1]) => _kindAt(_at + count);

  bool _take(Token kind) {
    if (_kind != kind) return false;
    _advance();
    return true;
  }

  /// Steps over the token that has to be next, and returns where it starts.
  int _expect(Token kind) {
    if (_kind != kind) _failWithout(kind);
    final place = _place;
    _advance();
    return place;
  }

  /// Fails as [kind] has to be next. What ends or starts something in the line
  /// of the token before is missing there, not where the next line starts.
  Never _failWithout(Token kind) {
    if (_at > 0 && kind != .closeBrace) {
      final last = _tokens.start(_at - 1);
      for (var i = last; i < _place; i++) {
        if (_tree.source[i] != 0x0a) continue;
        _fail("expected '${kind.text}' after this", last);
      }
    }
    _fail("expected '${kind.text}'");
  }

  Never _fail(String message, [int? place]) =>
      throw SyntaxFailure(place ?? _place, message);

  /// Fails if the source is in an older version of the language than the one
  /// that brought what starts at [place].
  void _since(int major, int minor, int place) {
    if (_version < LanguageVersion(major, minor)) {
      _fail('needs language version $major.$minor', place);
    }
  }

  /// The name of the token [at].
  NameId _nameAt(int at) {
    final name = _names.find(_tree.source, _tokens.start(at), _tokens.end(at));
    return name == .wildcard && !_version.hasWildcards ? .underscore : name;
  }

  NameId _name() {
    if (!_kind.isName) _fail('expected a name');
    if (_isAsync || _isGenerator) {
      if (_kind == .awaitWord || _kind == .yieldWord) {
        _fail(
          "'${_kind.text}' cannot be a name in an async or generator function",
        );
      }
    }
    final name = _nameAt(_at);
    _advance();
    return name;
  }

  /// The name of a type or of an import.
  NameId _typeIdentifier() {
    if (_kind.isName && !_kind.isTypeName) {
      _fail("'${_kind.text}' cannot name a type");
    }
    return _name();
  }

  /// A name, or `new` for the constructor without one.
  NameId _constructorName() {
    if (_kind == .newWord) _since(2, 15, _place);
    return _take(.newWord) ? .unnamed : _name();
  }

  /// Whether the token [at] follows the one before without anything between.
  bool _touches(int at) {
    final before = _tree.source[_tokens.start(at) - 1];
    return before > 0x20 && before != 0x2f;
  }

  void _push(Node node) => _items.add(node.index);

  Place _list(int from) => _tree.addList(_items, from);

  Node _add(Kind kind, int start, [Node? left, Node? right]) =>
      _tree.add(kind, start, left?.index ?? 0, right?.index ?? 0);

  /// What [read] returns from inside of brackets.
  Node _within(Node Function() read) {
    final allowsFunctions = _allowsFunctions, colons = _colons;
    _allowsFunctions = true;
    _colons = 0;
    final node = read();
    _allowsFunctions = allowsFunctions;
    _colons = colons;
    return node;
  }
}
