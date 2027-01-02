import 'dart:convert' show utf8;
import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart' show Workspace;
import 'package:dartc_syntax/dartc_syntax.dart';

import 'options.dart';
import 'packages.dart';

/// Where the tests of the project here are, and those of the packages below it
/// that belong to the same workspace.
///
/// Throws [UsageError] if there are none.
List<String> testsHere() {
  final own = projectHere;
  if (own == null) {
    throw UsageError('There is no pubspec.yaml here or above. Name a test.');
  }
  final start = own == Directory.current.path ? '' : '$own/';
  final Workspace(:root, :members) = .around(
    own,
    File('$own/pubspec.yaml').readAsStringSync(),
  );
  final found = [
    for (final (:path, pubspec: _) in members)
      if ((path == '.' ? '$root/' : '$root/$path/') case final directory
          when directory.startsWith('$own/') &&
              Directory('${directory}test').existsSync())
        '$start${directory.substring(own.length + 1)}test',
  ];
  if (found.isNotEmpty) return found;
  throw UsageError(
    'There are no tests. They belong into ${start}test/, in files whose names '
    'end in _test.dart.',
  );
}

/// A file with tests, and what `package:test` lets the annotations of its first
/// directive say of all of them.
final class TestFile._(
  final String path, {

  /// Why its tests do not run, or null if they do.
  final String? skipped,

  /// The expression of its `@Timeout`.
  final String? timeout,

  /// The expression of its `@Tags`.
  final String? tags,
}) {
  /// Reads what is at the top of the file at [path].
  factory(String path) {
    final source = File(path).readAsBytesSync(), tree = Tree();
    final Node unit;
    try {
      unit = Parser(Names()).parse(tree, source, skipsBodies: true);
    } on SyntaxFailure {
      // The compiler tells where.
      return TestFile._(path);
    }
    final directives = tree.leftPlace(unit);
    if (tree.count(directives) == 0) return TestFile._(path);
    final first = tree.itemNode(directives, 0), all = tree.annotations(first);
    String? skipped, timeout, tags;
    for (var i = 0; i < tree.count(all); i++) {
      final end = i + 1 < tree.count(all) ? tree.itemNode(all, i + 1) : first;
      final text = utf8.decode(
        source.sublist(tree.start(tree.itemNode(all, i)), tree.start(end)),
      );
      final match = _annotation.firstMatch(text);
      if (match == null) continue;
      final said = _textIn(match[2]!);
      switch (match[1]) {
        case 'Timeout':
          timeout = 'Timeout${match[2]}';
        case 'Tags':
          tags = 'Tags${match[2]}';
        case 'Skip':
          skipped ??= said ?? 'skipped';
        default:
          if (said != null && !Selector(said).matches(_platform)) {
            skipped ??= 'only for $said';
          }
      }
    }
    return TestFile._(path, skipped: skipped, timeout: timeout, tags: tags);
  }

  /// The directory of the package that has it, where its tests run: the nearest
  /// one around with a pubspec.yaml, or else the current one.
  String get package {
    for (var at = File(path).absolute.parent; ; at = at.parent) {
      if (File('${at.path}/pubspec.yaml').existsSync()) return at.path;
      if (at.parent.path == at.path) return '.';
    }
  }

  /// An annotation of `package:test`, with or without the prefix of an import.
  /// The `@` of one without arguments is at the end of what is in front of it.
  static final _annotation = RegExp(
    r'^@?\s*(?:\w+\s*\.\s*)?(TestOn|Skip|Timeout|Tags)\b(.*?)[@\s]*$',
    dotAll: true,
  );

  /// The text that the first argument in [arguments] is, if it is a string.
  static String? _textIn(String arguments) {
    var said = '';
    var match = _string.matchAsPrefix(arguments, arguments.indexOf('(') + 1);
    while (match != null) {
      said += match[2]!;
      match = _string.matchAsPrefix(arguments, match.end);
    }
    return said.isEmpty ? null : said;
  }

  /// A string, with the space and the comments in front of it.
  static final _string = RegExp(
    r"""(?:\s|//[^\n]*|/\*.*?\*/)*r?('{3}|"{3}|['"])(.*?)\1""",
    dotAll: true,
  );

  /// What a selector can ask for that is true here.
  static final _platform = {
    'vm',
    'exe',
    if (!Platform.isWindows) 'posix',
    Platform.isMacOS ? 'mac-os' : Platform.operatingSystem,
  };

  /// The files that [paths] name, and those below them that end in
  /// `_test.dart`, in order.
  static List<TestFile> below(List<String> paths) {
    final found = <String>{};
    for (final path in paths) {
      if (Directory(path).existsSync()) {
        found.addAll(
          [
            for (final file in Directory(path).listSync(recursive: true))
              if (file is File && file.path.endsWith('_test.dart')) file.path,
          ]..sort(),
        );
      } else if (File(path).existsSync()) {
        found.add(path);
      } else {
        throw UsageError('There is no file or directory "$path".');
      }
    }
    return [for (final path in found) TestFile(path)];
  }
}

/// The condition of a `@TestOn`, such as `vm && !windows`.
/// [Reference](https://pub.dev/packages/test#platform-selectors)
final class Selector(final String _text) {
  late final List<String> _tokens = [
    for (final match in RegExp(r'[\w-]+|&&|\|\||\S').allMatches(_text))
      match[0]!,
  ];
  var _at = 0;
  Set<String> _true = const {};

  /// Whether this holds where the names in [names] are true and no others.
  bool matches(Set<String> names) {
    _at = 0;
    _true = names;
    return _choice();
  }

  bool _take(String token) {
    if (_tokens.elementAtOrNull(_at) != token) return false;
    _at++;
    return true;
  }

  bool _choice() {
    final condition = _either();
    if (!_take('?')) return condition;
    final yes = _choice();
    _take(':');
    final no = _choice();
    return condition ? yes : no;
  }

  bool _either() {
    var holds = _both();
    while (_take('||')) {
      holds = _both() || holds;
    }
    return holds;
  }

  bool _both() {
    var holds = _single();
    while (_take('&&')) {
      holds = _single() && holds;
    }
    return holds;
  }

  bool _single() {
    if (_take('!')) return !_single();
    if (_take('(')) {
      final holds = _choice();
      _take(')');
      return holds;
    }
    return _true.contains(_tokens.elementAtOrNull(_at++));
  }
}
