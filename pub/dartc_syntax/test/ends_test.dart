import 'dart:convert';

import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

void main() {
  test('a node ends where the last of its tokens does', () {
    const code =
        "var a = b.c(1, [2]) + -d.e /* f */ ;\nvar g = '\${h}i' /* j */, "
        'k = 12 /* l */, m = n is o ? [34, 56] : [p ? 7 : 8];';
    final source = utf8.encode(code), tree = Tree();
    Parser(Names()).parse(tree, source);
    final found = {
      for (var i = 1; i < tree.length; i++)
        '${tree.kind(Node(i)).name} ${_textOf(tree, Node(i))}',
    };
    expect(
      found,
      containsAll([
        'call (1, [2])',
        'list [2]',
        'add + -d.e',
        'property e',
        'negate -d.e',
        "interpolation '\${h}i'",
        'integer 12',
        'integer 34',
        'list [34, 56]',
        'integer 7',
      ]),
    );
  });

  test('without a node, a token ends', () {
    String token(String code, int at) {
      final source = utf8.encode(code);
      final end = Parser(Names()).endOf(source, at);
      return utf8.decode(source.sublist(at, end), allowMalformed: true);
    }

    expect(token('var name = 1;', 4), 'name');
    expect(token('var name = 100 ;', 11), '100');
    expect(token('a ??= b', 2), '??=');
    expect(token('a = 1', 5), '');
    expect(token("a = 'b", 4), "'");
    expect(token("a = '\$b", 4), "'");
    expect(token("a = '\$b c' /* d */;", 4), "'\$b c'");
    expect(token("a = 'b' /* c */;", 4), "'b'");
    expect(token('void f(int name, int other) {}', 11), 'name');
    expect(token('a = é', 4), isNotEmpty);
  });
}

String _textOf(Tree tree, Node node) {
  final start = tree.start(node);
  final end = Parser(Names()).endOf(tree.source, start, node: node);
  return utf8.decode(tree.source.sublist(start, end));
}
