import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

import 'support/printer.dart';
import 'support/reference.dart';
import 'support/tokens.dart';

final _names = Names();

void main() {
  test('reads all sources as another parser does', () async {
    final libraries = await Isolate.resolvePackageUri(
      Uri.parse('package:dartc_syntax/'),
    );
    final root = Directory.fromUri(libraries!.resolve('../../../'));
    final files = [
      for (final part in [
        'pub/dartc_libraries/lib',
        'pub/dartc_syntax',
        'test',
      ])
        ...Directory('${root.path}$part').listSync(recursive: true),
    ];
    var count = 0;
    for (final file in files.whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      final List<String> expected;
      try {
        expected = ordered(reference(source, file.absolute.path));
      } on ArgumentError {
        // What the grammar does not allow is not compared.
        continue;
      }
      // The places are those of bytes here.
      if (source.length != file.lengthSync()) continue;
      expect(tokensOf(utf8.encode(source)), expected, reason: file.path);
      count++;
    }
    expect(count, greaterThan(400));
  });

  test('each node is a part of one other', () async {
    final libraries = await Isolate.resolvePackageUri(
      Uri.parse('package:dartc_syntax/'),
    );
    final root = Directory.fromUri(libraries!.resolve('../../'));
    for (final part in ['dartc_libraries/lib', 'dartc_syntax']) {
      for (final file in Directory(
        '${root.path}$part',
      ).listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final tree = Tree(),
            unit = Parser(_names).parse(tree, file.readAsBytesSync());
        expect(_partsOf(tree, unit), tree.length - 1, reason: file.path);
      }
    }
  });

  test('ends a name in a string before the text behind it', () {
    final source = utf8.encode(r"var a = '$b$c ${d<e>} $this';");
    expect(tokensOf(source).join(' '), contains('b @11 c @13 d < ⟨t e ⟩ >'));
  });

  test('pairs brackets where the columns of the tokens grow', () {
    for (var count = 4080; count < 4100; count++) {
      final source = utf8.encode('var a = [${'b,' * (count ~/ 2)}((c))];');
      expect(tokensOf(source).length, count ~/ 2 + 12);
    }
  });

  test('reads the body of a function on its own', () {
    final texts = _bodiesOf('class C { f() async { await a; } g() => b; }');
    expect(texts, ['⟨s { ⟨s ⟨e await a ⟩ ⟩ } ⟩', '=> b']);
  });
}

/// The bodies of the functions in the class [text], each read on its own.
List<String> _bodiesOf(String text) {
  final source = utf8.encode(text);
  final tree = Tree(), parser = Parser(_names);
  final unit = parser.parse(tree, source, skipsBodies: true);
  final type = tree.itemNode(tree.rightPlace(unit), 0);
  final members = ClassParts(tree.rightPlace(type)).members(tree);
  final bodies = [
    for (var i = 0; i < tree.count(members); i++)
      FunctionParts(tree.rightPlace(tree.itemNode(members, i))).body(tree),
  ];
  final places = [
    for (final body in bodies) (tree.left(body), tree.right(body)),
  ];
  return [
    for (final (start, end) in places)
      (Printer(
        tree,
        _names,
      )..add(parser.parseBody(tree, source, start, end))).tokens.join(' '),
  ];
}

/// How many nodes are in [unit], which are all different.
int _partsOf(Tree tree, Node unit) {
  final seen = <int>{};
  void see(Node node) {
    if (!seen.add(node.index)) fail('${tree.kind(node)} is in two others.');
    final annotations = tree.annotations(node);
    for (var i = 0; i < tree.count(annotations); i++) {
      see(tree.itemNode(annotations, i));
    }
    eachPart(tree, node, see);
  }

  see(unit);
  return seen.length;
}
