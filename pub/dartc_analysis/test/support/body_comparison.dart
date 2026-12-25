import 'package:analyzer/dart/element/element.dart';
import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_sources/dartc_sources.dart' as old;
import 'package:dartc_syntax/dartc_syntax.dart';

import 'disk.dart';
import 'expected_types.dart';

/// Holds the types of all expressions of the program at [root] against those
/// that the analyzer finds.
Future<({int same, List<String> different})> compareBodies(
  DiskSources sources,
  Uri root,
) async {
  final reference = await old.Program.load(
    root.toFilePath(),
    old.StandardLibraries.read(sources.checkout),
  );
  final expected = <Uri, Map<int, String>>{};
  final (:own, :standard, :read) = reference.sources;
  for (final library in <LibraryElement>{...own, ...standard}) {
    for (final (index, unit) in read(library).indexed) {
      final path = library.fragments[index].source.fullName;
      final uri = path.startsWith('/dartc/lib/')
          ? sources.libraries.resolve(path.substring(11))
          : Uri.file(path);
      final places = _placesIn(sources.read(uri)!);
      expected[uri] = (ExpectedTypes()..read(unit)).types.map(
        (offset, type) => MapEntry(places[offset], type),
      );
    }
  }
  await reference.close();
  return _Comparison(Program(sources, root), expected).run();
}

/// The places in bytes of the UTF-16 code units of a source.
List<int> _placesIn(List<int> source) => [
  for (final (index, byte) in source.indexed)
    if (byte & 0xc0 != 0x80) ...[index, if (byte >= 0xf0) index],
];

final class _Comparison(
  final Program _program,
  final Map<Uri, Map<int, String>> _expected,
) {
  int _same = 0;
  final _different = <String>[];
  late final _texts = TypeTexts(
    _program.names,
    _program.types,
    _program.declarations,
  );

  ({int same, List<String> different}) run() {
    final declarations = _program.declarations;
    for (var i = 1; i < declarations.length; i++) {
      final id = DeclarationId(i);
      switch (declarations.kind(id)) {
        case .function || .constructor || .variable || .constant:
          _compare(id);
        default:
          break;
      }
    }
    return (same: _same, different: _different);
  }

  void _compare(DeclarationId id) {
    final declarations = _program.declarations, file = declarations.fileOf(id);
    final expected = _expected[file.uri];
    if (expected == null) return;
    final TypedBody body;
    try {
      body = Inference(_program, id).infer();
    } on ProgramFailure catch (failure) {
      _different.add('failure $failure');
      return;
    } on Error catch (error, trace) {
      final place = _at(file, file.tree.start(declarations.nodeOf(id)));
      final lines = '$trace'.split('\n').take(4).join(' ');
      _different.add('crash $error $place $lines');
      return;
    }
    final tree = file.tree;
    void see(Node node) {
      final type = body.type(node), kind = tree.kind(node);
      final place = tree.start(node);
      if (type != TypeId.none && _isCompared(kind)) {
        final own = _texts.of(type), other = expected[place];
        if (own == other) {
          _same++;
        } else if (other != null) {
          _different.add('${_at(file, place)}: $kind $own instead of $other');
        }
      }
      eachPart(tree, node, see);
    }

    see(declarations.nodeOf(id));
  }

  static bool _isCompared(Kind kind) =>
      kind.index < Kind.namedType.index && kind != .cascadeTarget ||
      kind == .variable ||
      kind == .parameter ||
      kind == .loopVariable ||
      kind == .variablePattern;

  static String _at(SourceFile file, int offset) {
    final source = file.tree.source;
    var line = 1, start = 0;
    for (var i = 0; i < offset; i++) {
      if (source[i] == 0x0a) {
        line++;
        start = i + 1;
      }
    }
    return '${file.uri.pathSegments.last}:$line:${offset - start + 1}';
  }
}
