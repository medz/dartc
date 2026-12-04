import 'dart:io';

import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/expectations.dart';

const _fixture = 'test/programs/core/local_iterator_fields.dart';

Iterable<HirInstruction> _operations(HirFunction function) => [
  for (final block in function.blocks) ...[
    ...block.instructions,
    if (block.terminator case HirInvoke(:final call)) call,
  ],
];

void main() {
  test('reading an unset numeric field still requires the object', () {
    final field = HirField('n', .integer);
    final target = HirClass('Local', null, [field]);
    final block = HirBlock();
    final object = block.add(HirNew(target));
    block.end(HirExit(block.add(HirLoad(field, object))));
    final main = HirFunction('main', const [])..define([block]);
    final module = HirModule(main, [main], classes: [target]);
    final optimized = optimizeProgram(
      module,
      enabled: {Optimization.scalarReplace},
    );
    expect(
      HirInterpreter(optimized).run,
      throwsA(
        isA<StateError>().having((e) => e.message, 'field', 'n is not set.'),
      ),
    );
    expect(_operations(optimized.main).whereType<HirNew>(), hasLength(1));
  });

  test('a known list factory keeps indexed access direct', () async {
    final source =
        '''
${_countFlags('fixed', false)}
${_countFlags('growable', true)}
void main() {
  for (var n = 0; n < 10; n++) {
    print(fixed(n));
    print(growable(n));
  }
}
''';
    final module = optimizeProgram(await translate(source));
    final interpreter = HirInterpreter(module)..run();
    expect(Expectations.linesOf(interpreter.output), [
      for (var n = 0; n < 10; n++) ...['${(n + 1) ~/ 2}', '${(n + 1) ~/ 2}'],
    ]);
    for (final name in ['fixed', 'growable']) {
      final f = module.functions.singleWhere((f) => f.name == name);
      final calls = _operations(f).whereType<HirVirtualCall>();
      expect(
        calls.where((c) => c.selector.name == '[]' || c.selector.name == '[]='),
        isEmpty,
        reason: f.name,
      );
      if (name == 'fixed') {
        expect(
          _operations(f)
              .whereType<HirCall>()
              .where((c) => c.target.name.endsWith('.[]=')),
          isEmpty,
        );
      }
    }
  });

  for (final replaces in [true, false]) {
    final enabled = {...Optimization.values};
    if (!replaces) enabled.remove(Optimization.scalarReplace);
    test(
      'finalizable and borrowed owners survive C calls (scalar replacement $replaces)',
      () async {
        final module = optimizeProgram(
          await translate(_borrowed),
          enabled: enabled,
        );
        final function = module.functions.singleWhere(
          (f) => f.name == 'length',
        );
        final all = _operations(function);
        final owner = all.whereType<HirNew>().singleWhere(
          (op) => op.target.name == 'Owner',
        );
        final call = all.whereType<HirCall>().singleWhere(
          (op) => op.target.name == 'strlen',
        );
        final pointer = call.arguments.single;
        expect(
          all.whereType<HirStore>().any(
            (op) =>
                op.object == pointer &&
                op.field.name == '_owner' &&
                op.value is HirNewArray,
          ),
          isTrue,
        );
        expect(_keepsAfter(function, call, owner), isTrue);
        final wrapper = call.target as HirFunction;
        final native = _operations(wrapper)
            .whereType<HirMachine>()
            .singleWhere((op) => op.op == .callNative);
        expect(
          _keepsAfter(wrapper, native, wrapper.entry.parameters.single),
          isTrue,
        );
      },
    );
    test(
      'scalar replacement $replaces preserves identity and side effects',
      () async {
        final source = File(_fixture).readAsStringSync();
        final module = optimizeProgram(
          await translate(source),
          enabled: enabled,
        );
        verifyHir(module);
        final interpreter = HirInterpreter(module)..run();
        expect(
          Expectations.linesOf(interpreter.output),
          Expectations.of(source).output,
        );
        final allocations = module.functions
            .expand(_operations)
            .whereType<HirNew>();
        for (final name in ['Counter', 'Slot']) {
          expect(allocations.any((op) => op.target.name == name), !replaces);
        }
        expect(allocations.any((op) => op.target.name == 'Published'), isTrue);
        expect(
          allocations.any((op) => op.target.name == 'HasIdentity'),
          isTrue,
        );
        for (final name in ['listSum', 'chains']) {
          _expectIterators(
            module,
            module.functions.singleWhere((f) => f.name == name),
            replaces,
          );
        }
      },
    );
  }
}

String _countFlags(String name, bool growable) =>
    '''
int $name(int n) {
  final flags = List<bool>.filled(n, false, growable: $growable);
  for (var i = 0; i < n; i += 2) {
    flags[i] = true;
  }
  var count = 0;
  for (var i = 0; i < n; i++) {
    if (flags[i]) count++;
  }
  return count;
}
''';

void _expectIterators(HirModule module, HirFunction function, bool replaced) {
  final body = _operations(function);
  bool allocates(Iterable<HirInstruction> ops) =>
      ops.whereType<HirNew>().any((op) => op.target.name.endsWith('Iterator'));
  if (!replaced) {
    final getters = {
      for (final call in body.whereType<HirVirtualCall>())
        if (call.selector.name == 'get iterator')
          ...module.dispatch[call.selector]!.values,
      for (final call in body.whereType<HirCall>())
        if (call.target case final HirFunction target
            when const {
              'get iterator',
              'iterator',
            }.contains(target.name.split('.').last))
          target,
    };
    expect(
      allocates(body) ||
          getters.isNotEmpty && getters.every((f) => allocates(_operations(f))),
      isTrue,
      reason: function.name,
    );
    return;
  }
  expect(allocates(body), isFalse, reason: function.name);
  const protocol = {
    'get iterator',
    'iterator',
    'moveNext',
    'get current',
    'where',
    'map',
  };
  final remaining =
      [
        for (final op in body)
          switch (op) {
            HirVirtualCall(:final selector) => selector.name,
            HirCall(:final target) => target.name,
            _ => '',
          },
      ].where(
        (name) =>
            name.contains('Iterator.') ||
            protocol.contains(name.split('.').last),
      );
  expect(remaining, isEmpty, reason: function.name);
}

bool _keepsAfter(HirFunction function, HirInstruction call, HirValue owner) {
  final block = function.blocks.singleWhere(
    (b) => b.instructions.contains(call),
  );
  return block.instructions
      .skip(block.instructions.indexOf(call) + 1)
      .whereType<HirMachine>()
      .any((op) => op.op == .addressOf && op.arguments.single == owner);
}

const _borrowed = '''
import 'dart:ffi';
import 'dart:typed_data';

@Native<Size Function(Pointer<Uint8>)>(isLeaf: true)
external int strlen(Pointer<Uint8> value);

class Owner implements Finalizable {
  final Uint8List bytes;
  Owner(this.bytes);
}

int length(int seed) {
  final owner = Owner(Uint8List(2));
  owner.bytes[0] = seed;
  return strlen(owner.bytes.address);
}

void main() => print(length(65));
''';
