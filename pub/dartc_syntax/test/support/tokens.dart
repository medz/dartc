import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'printer.dart';

/// The tokens of a whole [source] with the marks of a [Printer].
List<String> tokensOf(List<int> source) {
  final names = Names();
  final tree = Tree();
  final unit = Parser(names).parse(tree, Uint8List.fromList(source));
  return (Printer(tree, names)..add(unit)).tokens;
}
