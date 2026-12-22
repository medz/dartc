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

typedef Unary = Int64 Function(Int64);
int guarded(int value) {
  try {
    return value == 0 ? 0 : guarded(value - 1);
  } catch (_) {
    return 0;
  }
}

int invoke(int value) => guarded(value);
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
        ('invoke', 'Unary'),
        ('guarded', 'Unary'),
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
    final object = await plan.library([exports['add']!, exports['same']!]);
    expect(object.exports.keys, unorderedEquals(['add', 'same']));
  });

  test('an internal call of an export that is not built is refused', () async {
    final refused = await refusal([exports['invoke']!, exports['guarded']!]);
    expect(
      refused.reason,
      'using a function returning type int: `guarded(value)`',
    );
    expect(refused.position, (path: path, line: 31, column: 26));
  });

  test('a pointer entry reports the first unsupported expression', () async {
    expect((await refusal([])).reason, 'a library without C entries');
    final refused = await refusal([exports['evaluate']!]);
    expect(
      refused.reason,
      'calling unawaited: `unawaited(_run(delta, result))`',
    );
    expect(refused.position, (path: path, line: 15, column: 3));
  });
}
