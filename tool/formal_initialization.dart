part of 'formal.dart';

/// Check the real constructor and calls with shuffled parameter bindings.
/// The prefix ends when execution resumes after the initializer.
Future<int> _checkInitializers(StringBuffer out) async {
  final library = await _userMir('test/collection/wide.dart');
  final entry = library.values.singleWhere(
    (f) => f.declaration.name == 'build',
  );
  var checked = _checkInitializer(out, library, entry);
  final random = Random(364);
  const v = ValueId.new;
  const sig = CallSignature(references: {0});
  for (var k = 0; k < 8; k++) {
    final n = 7 + k;
    final fields = (List.generate(n, (i) => i)..shuffle(random)).skip(1);
    final callee = MirFunction(_outside, [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1), v(2)],
        [
          (v(3), IntLiteral(random.nextInt(65536))),
          for (final i in fields) (v(i + 4), WriteField(v(0), i, v(1 + i % 3))),
          (v(n + 4), NullLiteral()),
        ],
        Return(v(n + 4)),
      ),
    ], signature: sig);
    final owner = k.isEven ? (library: 'consumer', name: 'caller') : _self;
    final caller = MirFunction(owner, [
      BasicBlock(
        const BlockId(0),
        [v(0), v(1)],
        [
          (v(2), NewInstance(3, n, storage: .heap)),
          (
            v(3),
            StaticCall(_outside, [
              v(2),
              v(k % 2),
              v(1 - k % 2),
            ], signature: sig),
          ),
        ],
        Return(v(2)),
      ),
    ], signature: const CallSignature(returnsReference: true));
    checked += _checkInitializer(
      out,
      {owner: caller, _outside: callee},
      caller,
      control: k == 0,
    );
  }
  return checked;
}

int _checkInitializer(
  StringBuffer out,
  Map<Declaration, MirFunction> library,
  MirFunction caller, {
  bool control = false,
}) {
  final arities = {
    for (final f in library.values) f.declaration: f.parameters.length,
  };
  final block = caller.blocks.singleWhere(
    (b) => b.definitions.firstOrNull?.$2 is NewInstance,
  );
  final (id, allocation) = block.definitions.first;
  final call = block.definitions[1].$2 as StaticCall;
  final callee = library[call.target]!;
  final result = LeafInliner(library)
      .inline(caller, maxValues: caller.valueLimit + callee.valueLimit);
  verifyMir(caller, .frontend, arities);
  verifyMir(callee, .frontend, arities);
  verifyMir(result, .libraryOptimization, arities);
  final expanded = result.blocks.singleWhere((b) => b.id == block.id);
  final resume = block.definitions.skip(2).firstOrNull?.$1;
  final prefix = expanded.definitions.skip(1).takeWhile((d) => d.$1 != resume);
  final n = (allocation as NewInstance).fields;
  final inputs =
      '$n ${id.index} ${_values(call.arguments)} ${_initializerMir(callee)}';
  void check(Iterable<(ValueId, MirOp)> writes, bool valid) {
    final body = result.withBlocks([
      BasicBlock(expanded.id, expanded.parameters, writes, expanded.end),
    ]);
    out.writeln(
      'example : initialization.accepts $inputs ${_initializerMir(body)} = $valid := by decide +kernel',
    );
  }

  check(prefix, true);
  _loweredInitializer(out, result, id, resume, inputs, control);
  if (control) {
    final (dest, op) = prefix.firstWhere((d) => d.$2 is WriteField);
    final WriteField(:receiver, :field, :value) = op as WriteField;
    for (final error in [
      WriteField(receiver, (field + 1) % n, value),
      WriteField(receiver, field, id),
      WriteField(value, field, value),
      WriteField(receiver, field, value, reference: true),
    ]) {
      check([for (final d in prefix) d.$1 == dest ? (dest, error) : d], false);
    }
    check(prefix.where((d) => d.$1 != dest), false);
  }
  return prefix.where((d) => d.$2 is WriteField).length;
}

void _loweredInitializer(
  StringBuffer out,
  MirFunction result,
  ValueId id,
  ValueId? resume,
  String inputs,
  bool control,
) {
  final lir = result.lower();
  final join = lir.blocks.singleWhere((b) => b.parameters.contains(id));
  final stores = join.definitions.takeWhile((d) => d.$1 != resume);
  void check(Iterable<(ValueId, WordOp)> writes, bool valid) {
    final lowered = lir.withBlocks([
      BasicBlock(join.id, join.parameters, writes, join.end),
    ]);
    final code = _leanBlocks(
      lowered,
      (op) => switch (op) {
        ConstI64(:final bits) => '(.lit $bits)',
        StoreWord(
          :final address,
          :final value,
          :final offset,
          width: AccessWidth.word,
        ) =>
          '(.other $offset [${address.index},${value.index}])',
        _ => throw StateError('Unexpected initializer operation $op'),
      },
    );
    out.writeln(
      'example : initialization.lowered $inputs $code ${resume == null} = $valid := by decide +kernel',
    );
  }

  check(stores, true);
  if (control) {
    final code = stores.toList();
    final i = code.indexWhere((d) => d.$2 is StoreWord);
    final (dest, store) = code[i];
    final StoreWord(:address, :value, :width, :offset) = store as StoreWord;
    check(code.take(code.length - 1), false);
    code[i] = (dest, StoreWord(address, value, width, offset + 8));
    check(code, false);
  }
}

String _initializerMir(MirFunction f) => _leanBlocks(
  f,
  (op) => switch (op) {
    IntLiteral(:final value) => '(.lit $value)',
    NullLiteral() => '(.lit 0)',
    WriteField(:final receiver, :final field, :final value, reference: false) =>
      '(.other $field [${receiver.index},${value.index}])',
    WriteField(:final receiver, :final field, :final value) =>
      '(.write ${receiver.index} $field ${value.index})',
    _ => throw StateError('Unexpected initializer operation $op'),
  },
);
