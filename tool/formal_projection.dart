part of 'formal.dart';

/// Distinguish field loads from ordinary effects. The ids of external
/// results are preserved through local projection, even for indirect calls.
final class _LocalEffects(final StringBuffer out) {
  final _tags = <Object, int>{};
  int checked = 0;

  String _encode(MirOp op) {
    final operands = _values(mirInputs(op));
    switch (op) {
      case NewInstance(storage: .frame, fields: final n) ||
          NewCells(count: final n):
        return '(.frame [$n])';
      case ReadCell(area: final a, slot: final i) ||
          ReadField(receiver: final a, field: final i, reference: false):
        return '(.read ${a.index} $i)';
      case WriteCell(slot: final field) ||
          WriteField(:final field, reference: false):
        return '(.other ${10 + field} $operands)';
      case WriteField(:final receiver, :final field, :final value):
        return '(.write ${receiver.index} $field ${value.index})';
      default:
        break;
    }
    final tag = switch (op) {
      KeepAlive() => 1,
      FunctionReference(target: nativeAllocate) => 2,
      FunctionReference(target: nativeFree) => 3,
      Invoke() => 4,
      StaticCall(target: nativeAllocate) => 5,
      StaticCall(target: nativeFree) => 6,
      _ => _opcode(op),
    };
    return '(.other $tag $operands)';
  }

  int _opcode(MirOp op) {
    final key = switch (op) {
      StaticCall(:final target, :final signature) => (target, signature),
      IntLiteral(:final value) => (IntLiteral, value),
      IntAdd() ||
      IntSubtract() ||
      IntToString() ||
      NullLiteral() ||
      ListLength() => op.runtimeType,
      _ => throw StateError('Unmodelled scalar operation $op'),
    };
    return _tags.putIfAbsent(key, () => 1024 + 2 * _tags.length);
  }

  void check(MirFunction before, MirFunction after, bool accepts) {
    final f = _leanBlocks(before, _encode);
    final g = _leanBlocks(after, _encode);
    if (accepts) {
      if (f == g) throw StateError('No local frame or native call changed.');
      checked++;
    }
    out.writeln(
      'example : localWords.accepts $f $g = $accepts := by decide +kernel',
    );
  }

  void calls(MirFunction f) {
    final g = f.optimize();
    check(f, g, true);
    final b = g.blocks.single;
    final ds = b.definitions;
    final site = ds.indexWhere(
      (d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == nativeFree,
    );
    if (site < 0) return;
    final (id, drop) = ds[site];
    final args = (drop as StaticCall).arguments;
    for (final replacement in <List<_MirDef>>[
      [],
      [(id, StaticCall(nativeAllocate, args))],
      [
        (id, StaticCall(nativeFree, [g.parameters.last])),
      ],
      [ds[site], ds[site]],
      [ds[site + 1], ds[site]],
    ]) {
      final wrong = [...ds]
        ..replaceRange(
          site,
          site + (replacement.firstOrNull == ds[site + 1] ? 2 : 1),
          replacement,
        );
      check(
        f,
        g.withBlocks([BasicBlock(b.id, b.parameters, wrong, b.end)]),
        false,
      );
    }
  }
}

Map<Declaration, MirFunction> _userCalls(
  Map<Declaration, MirFunction> all,
  Declaration root,
) {
  final live = <Declaration, MirFunction>{};
  final pending = [root];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (live.containsKey(id)) continue;
    if (all[id] case final f?) {
      live[id] = f;
      pending.addAll(f.callees);
    }
  }
  return live;
}

Future<void> _localProjections(
  StringBuffer out,
  Map<Declaration, MirFunction> library,
) async {
  Map<Declaration, MirFunction> verify(Map<Declaration, MirFunction> all) {
    final root = all.keys.firstWhere((id) => id.name == 'main');
    final reached = scopeRegistrations(_userCalls(all, root));
    final expanded = LeafInliner(reached)
        .inlineProducts(root, maxValues: arm.maxValues ~/ 2);
    _rewrote(
      reached.length - expanded.length,
      'factory expansion in ${root.library}',
    );
    for (final builder in reached.keys) {
      if (!expanded.containsKey(builder)) {
        _expandedProduct(out, reached, expanded, builder);
      }
    }
    return expanded;
  }

  verify(await _userMir('test/collection/objects.dart'));
  verify(await _userMir('test/collection/properties.dart'));
  final effects = _LocalEffects(out);
  for (final all in [
    library,
    await _userMir('test/parallel/products.dart'),
    await _userMir('test/crossing/callback.dart'),
  ]) {
    final expanded = verify(all);
    final placed = placeInstances(expanded);
    final leaves = LeafInliner(placed);
    for (final body in placed.values) {
      if (body.blocks.length != 1 ||
          !body.blocks.single.definitions.any((d) => d.$2 is NewInstance)) {
        continue;
      }
      final f = leaves.inline(body, maxValues: arm.maxValues ~/ 2);
      verifyMir(f, .libraryOptimization, {
        for (final d in placed.values) d.declaration: d.parameters.length,
      }, structured: true);
      effects.calls(f);
    }
  }
  if (effects.checked != 5) throw StateError('Missing projected calls.');
  _scalarCells(effects);
  _rewrote(effects.checked, 'private scalar words and native calls');
}

void _scalarCells(_LocalEffects effects) {
  const v = ValueId.new;
  final rng = Random(364263);
  for (final object in [false, true]) {
    MirOp write(int i, ValueId value) =>
        object ? WriteField(v(2), i, value) : WriteCell(v(2), i, value);
    MirOp read(int i) => object ? ReadField(v(2), i) : ReadCell(v(2), i);
    MirFunction body(List<_MirDef> definitions, ValueId result) => MirFunction(
      (library: 'private', name: 'fields'),
      [
        BasicBlock(const BlockId(0), [v(0), v(1)], definitions, Return(result)),
      ],
    );
    for (final width in [1, 2, 7, 16]) {
      final allocate = object ? NewInstance(null, width) : NewCells(width);
      final ds = <_MirDef>[(v(2), allocate)];
      var result = v(0);
      ValueId push(MirOp op) {
        final id = v(ds.length + 2);
        ds.add((id, op));
        return id;
      }

      for (var i = 0; i < width; i++) {
        push(write(i, v(i % 2)));
      }
      for (var i = 0; i < width; i++) {
        final field = rng.nextInt(width);
        final a = push(read(field));
        result = push(IntAdd(a, result));
        push(write(rng.nextInt(width), result));
      }
      final actual = push(read(0));
      final f = body(ds, actual);
      final g = f.optimize();
      verifyMir(f, .frontend, const {});
      verifyMir(g, .functionOptimization, const {});
      effects.check(f, g, true);
      if (width != 2) continue;
      final invalid = body(ds, ds[1].$1);
      try {
        verifyMir(invalid, .frontend, const {});
        throw StateError('A store produced a value.');
      } on SsaVerificationError catch (error) {
        if (error.value != ds[1].$1) rethrow;
      }
      effects.check(invalid, invalid, false);
      for (final bad in [
        body([ds.first, (v(3), read(0))], v(3)),
        body(ds, v(2)),
        body([...ds, (v(25), IntAdd(v(2), v(1)))], actual),
        if (object)
          body([
            ...ds,
            (v(25), WriteField(v(2), 0, v(1), reference: true)),
          ], actual),
      ]) {
        effects.check(bad, g, false);
        if (!bad.optimize().blocks.single.definitions.any(
          (d) => d.$1 == v(2),
        )) {
          throw StateError('An observable address was removed.');
        }
      }
    }
  }
}

/// Check the copied instructions and the whole control flow around each removed call.
void _expandedProduct(
  StringBuffer out,
  Map<Declaration, MirFunction> before,
  Map<Declaration, MirFunction> after,
  Declaration builder,
) {
  final caller = before.values.singleWhere((f) => f.callees.contains(builder));
  final factory = before[builder]!;
  final expanded = after[caller.declaration]!;
  verifyMir(expanded, .libraryOptimization, {
    for (final d in after.values) d.declaration: d.parameters.length,
  }, structured: true);
  final (index, at) = [
    for (final (i, b) in caller.blocks.indexed)
      for (final (j, (_, op)) in b.definitions.indexed)
        if (op is StaticCall && op.target == builder) (i, j),
  ].single;
  final keys = <Object, int>{};
  int number(Object key) => keys.putIfAbsent(key, () => keys.length);
  String encode(MirOp op) {
    final args = _values(mirInputs(op));
    if (op is StaticCall && op.target == builder) return '(.call $args)';
    if (op is NewInstance) {
      return '(.new ${number((op.classTag, op.fields, op.storage))})';
    }
    if (op is ReadField) {
      return '(.read ${op.receiver.index} ${number((op.field, op.reference))})';
    }
    final key = switch (op) {
      StaticCall(:final target, :final signature) => (target, signature),
      WriteField(:final field, :final reference) => (
        WriteField,
        field,
        reference,
      ),
      IntLiteral(:final value) => (IntLiteral, value),
      BinaryWord() => op.runtimeType,
      _ => op,
    };
    return '(.other ${number(key)} $args)';
  }

  void check(MirFunction body, bool valid) {
    out.writeln(
      'example : products.accepts ${_leanBlocks(caller, encode)} '
      '${_leanBlocks(factory, encode)} ${_leanBlocks(body, encode)} = $valid := by decide +kernel',
    );
  }

  check(expanded, true);
  check(caller, false);
  _productFaults(
    expanded,
    index,
    at,
    factory.blocks.single.definitions.length,
    check,
  );
  final original = LeafInliner(before)
      .inlineProducts(caller.declaration, maxValues: caller.valueLimit);
  if (original[caller.declaration] != caller || original[builder] != factory) {
    throw StateError('Expansion exceeded the SSA value limit.');
  }
}

void _productFaults(
  MirFunction expanded,
  int index,
  int at,
  int length,
  void Function(MirFunction, bool) check,
) {
  final b = expanded.blocks[index];
  final slice = b.definitions.sublist(at, at + length);
  final i = slice.indexWhere((d) => d.$2 is NewInstance);
  final create = slice[i].$2 as NewInstance;
  final j = slice.indexWhere((d) => d.$2 is StaticCall);
  final call = slice[j].$2 as StaticCall;
  void change(int offset, MirOp? op) {
    final wrong = [...b.definitions]
      ..replaceRange(at + offset, at + offset + 1, [
        if (op != null) (slice[offset].$1, op),
      ]);
    final block = BasicBlock(b.id, b.parameters, wrong, b.end);
    check(expanded.withBlocks([...expanded.blocks]..[index] = block), false);
  }

  change(j, null);
  change(
    i,
    NewInstance(create.classTag, create.fields + 1, storage: create.storage),
  );
  change(
    j,
    StaticCall(call.target, call.arguments.reversed, signature: call.signature),
  );
}
