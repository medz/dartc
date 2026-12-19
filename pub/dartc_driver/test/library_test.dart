import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_driver/dartc_driver.dart';
import 'package:test/test.dart';

const _source = '''
import 'dart:async';
import 'dart:ffi';

typedef Sum = Int64 Function(Int64, Int64);
typedef Same = Uint32 Function(Uint32);
typedef Evaluate = Void Function(Int64, Pointer<Int64>);

int add(int x, int y) => _clamp(x + y);

int _clamp(int sum) => sum < 0 ? 0 : sum;

int same(int x) => x;

void evaluate(int delta, Pointer<Int64> result) {
  unawaited(_run(delta, result));
}

Future<void> _run(int delta, Pointer<Int64> result) async {
  result.value = await Future<int>.value(delta);
}
''';

void main() {
  late String path;
  late ObjectPlan plan;
  late Map<String, CExport<Object?>> exports;

  setUp(() async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    path = (File('${work.path}/exports.dart')..writeAsStringSync(_source)).path;
    final contexts = AnalysisContextCollection(includedPaths: [path]);
    addTearDown(contexts.dispose);
    final session = contexts.contextFor(path).currentSession;
    final unit = (await LibraryResolver(session).resolve(path))!.single;
    final ast = unit.units.single.unit;
    plan = ObjectPlan([ast], target: .macosArm64);
    final types = NativeTypes(.macosArm64);
    FunctionType native(String name) =>
        unit.element.getTypeAlias(name)!.aliasedType as FunctionType;
    exports = {
      for (final (name, type) in [
        ('add', 'Sum'),
        ('same', 'Same'),
        ('evaluate', 'Evaluate'),
      ])
        name: (
          name: name,
          element: unit.element.getTopLevelFunction(name)!,
          native: native(type),
          signature: types.signature(native(type))!,
          unit: ast,
          node: ast.declarations.whereType<FunctionDeclaration>().singleWhere(
            (node) => node.name.lexeme == name,
          ),
        ),
    };
  });

  Future<SsaRefusal> refusal(List<CExport<Object?>> entries) async {
    try {
      await plan.library(entries);
    } on SsaRefusal catch (refused) {
      return refused;
    }
    fail('built a library from $entries');
  }

  test('a library exports each C entry and its reachable helpers', () async {
    final object = await plan.library([exports['add']!]);
    expect(object.exports.keys, ['add']);
  });

  test('a library refuses what it cannot own, at the export', () async {
    expect((await refusal([])).reason, 'a library without C entries');
    for (final (name, reason, line, column) in [
      ('evaluate', 'a C entry outside the SSA subset', 14, 6),
      ('same', 'a C entry with non-scalar parameters or result', 12, 5),
    ]) {
      final refused = await refusal([exports[name]!]);
      expect(refused.reason, reason);
      expect(refused.position, (path: path, line: line, column: column));
    }
  });
}
