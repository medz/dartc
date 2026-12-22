import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart' show AstNode;
import 'package:analyzer/dart/element/element.dart'
    show ExecutableElement, FieldElement;
import 'package:analyzer/dart/element/type.dart' show DartType, FunctionType;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

const _open = (library: 'test:loader', name: 'open');
const _bind = (library: 'test:loader', name: 'bind');
final _standard = StandardLibraries.read(
  Directory.current.uri.resolve('../../'),
);

/// Give the frontend a single native prototype and two load operations.
final class _Loader() implements ForeignTypes {
  final names = <String>[];
  final ids = <String?>[];
  static const word = ForeignValue(
    ForeignStorage(.signed, 8),
    [false],
    stride: 8,
    stack: null,
    indirect: false,
  );

  @override
  void checkName(String name, AstNode at) => names.add(name);

  @override
  Declaration codeAsset(String? id) {
    ids.add(id);
    return _open;
  }

  @override
  ({Declaration resolver, String slot, ForeignPrototype prototype})? binding(
    ExecutableElement target,
    AstNode at,
  ) => target.name == 'advance'
      ? (
          resolver: _bind,
          slot: 'advance',
          prototype: const ForeignPrototype([word], word, 0),
        )
      : null;

  @override
  ForeignPrototype? lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
  }) => null;

  @override
  int get localBinding => throw UnsupportedError('no paths in this program');

  @override
  ForeignStorage? storage(DartType type) => null;

  @override
  (int, ForeignStorage)? field(FieldElement field) => null;
}

Future<MirFunction> _command(String source, _Loader loader) async {
  final dir = Directory.systemTemp.createTempSync('dartc-native-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/main.dart')..writeAsStringSync(source);
  final program = await Program.load(file.path, _standard);
  final mir = LibraryMir(
    machine: (isMacOS: true, isArm64: true),
    program.units,
    entry: program.library.entryPoint!,
    standard: program.standard,
    foreign: loader,
  );
  return mir.command().singleWhere(
    (f) => mir.declarations[f.declaration]?.name == 'main',
  );
}

void main() {
  test('a nested call evaluates its argument and reuses the binding', () async {
    final body = await _command('''
import 'dart:ffi';
@Native<Int64 Function(Int64)>(assetId: 'image')
external int advance(int x);
int argument() { print(1); return 7; }
void main() { advance(advance(argument())); }
''', _Loader());
    expect(_calls(body), [
      'argument()',
      'bind(uncaught)',
      'bind(uncaught)(argument())',
      'bind(uncaught)(bind(uncaught)(argument()))',
      'runEvents()',
    ]);
  });

  test('aliases share a close state, separate opens do not', () async {
    final loader = _Loader();
    final body = await _command('''
import 'dart:ffi';
void main() {
  final first = DynamicLibrary.codeAsset('image');
  final alias = first;
  final second = DynamicLibrary.codeAsset('image');
  first.close();
  second.close();
  alias.close();
}
''', loader);
    expect(loader.ids, ['image', 'image']);
    expect(loader.names, loader.ids);
    expect(_calls(body), [
      'open(uncaught)',
      'open(uncaught)',
      'dlclose(open(uncaught))',
      'dlclose(open(uncaught))',
      'closed()',
      'recordTrace(closed(), 0)',
      'keepTrace(recordTrace(closed(), 0))',
      'throwObject(closed())',
    ]);
  });
}

/// Follow the acyclic caller, naming a successful result by the call that
/// produced it. In particular both opens return the *same* native handle.
List<String> _calls(MirFunction body) {
  final calls = <String>[];
  final blocks = body.indexBlocks();
  final values = <ValueId, Object>{};
  final cells = <(Object, int), Object>{};
  final seen = <BlockId>{};
  Object read(ValueId id) => values[id]!;
  String call(Object name, List<ValueId> arguments) {
    final event = '$name(${arguments.map(read).join(', ')})';
    calls.add(event);
    return event;
  }

  var block = body.blocks.first;
  while (seen.add(block.id)) {
    for (final (id, op) in block.definitions) {
      values[id] = switch (op) {
        IntLiteral(:final value) => value,
        NullLiteral() => 0,
        Uncaught() => 'uncaught',
        ConstantReference(:final symbol) => symbol,
        NewCells() => Object(),
        ForeignSlot(:final symbol) => symbol,
        ReadCell(:final area, :final slot) => cells[(read(area), slot)] ?? 0,
        WriteCell(:final area, :final slot, :final value) =>
          cells[(read(area), slot)] = read(value),
        StaticCall(:final target, :final arguments) => call(
          target.name,
          arguments,
        ),
        ForeignCall(:final address, :final arguments) => call(
          read(address),
          arguments,
        ),
        _ => fail('Unexpected ${op.runtimeType}'),
      };
    }
    if (block.end is Return) return calls;
    final edge = switch (block.end) {
      Branch(:final condition, :final yes, :final no) =>
        read(condition) == 0 ? no : yes,
      Jump(:final edge) => edge,
      _ => fail('Unexpected transfer'),
    };
    block = blocks[edge.block]!;
    values.addAll(
      Map.fromIterables(block.parameters, edge.arguments.map(read)),
    );
  }
  fail('Unexpected cycle');
}
