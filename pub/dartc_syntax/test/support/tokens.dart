import 'dart:typed_data';

import 'package:dartc_syntax/dartc_syntax.dart';

import 'printer.dart';
import 'reference.dart';

/// The tokens of a whole [source] with the marks of a [Printer], in one order.
List<String> tokensOf(List<int> source) {
  final names = Names();
  final tree = Tree();
  final unit = Parser(names).parse(tree, Uint8List.fromList(source));
  return ordered((Printer(tree, names)..add(unit)).tokens);
}
