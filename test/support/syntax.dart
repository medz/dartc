/// Reads the sources of this repository with the parser of dartc.
library;

import 'dart:io';

import 'package:dartc_syntax/dartc_syntax.dart';

export 'package:dartc_analysis/dartc_analysis.dart' show stringOf;
export 'package:dartc_syntax/dartc_syntax.dart';

/// The names in all sources.
final names = Names();

final _parser = Parser(names);

/// The syntax of the file at a path. The bodies of functions can be skipped,
/// and are read once something asks for them.
final class Syntax(final String path, {bool skipsBodies = false}) {
  final tree = Tree();

  this {
    unit = _parser.parse(
      tree,
      File(path).readAsBytesSync(),
      skipsBodies: skipsBodies,
    );
  }

  late final Node unit;

  late final _lines = lineStarts(tree.source);

  int get lineCount => _lines.length - 1;

  List<Node> get directives => all(tree.leftPlace(unit));
  List<Node> get declarations => all(tree.rightPlace(unit));

  List<Node> all(Place list) => [
    for (var i = 0; i < tree.count(list); i++) tree.itemNode(list, i),
  ];

  /// The name that [node] declares, or whose kind has a name on the left.
  String nameOf(Node node) => names.text(tree.leftName(node));

  /// Calls [see] with [node] and all in it.
  void visit(Node node, void Function(Node node) see) {
    see(node);
    for (final annotation in all(tree.annotations(node))) {
      visit(annotation, see);
    }
    eachPart(tree, node, (part) => visit(part, see));
  }

  ({int line, int column}) positionOf(int offset) =>
      positionAmong(tree.source, _lines, offset);
}
