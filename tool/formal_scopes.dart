part of 'formal.dart';

/// Names unrelated instructions by identity. A changed constant, call or
/// store must not be mistaken for a surviving operation with the same inputs.
final class _ResourceMir(final Declaration initializer) {
  final atoms = Map<MirOp, int>.identity();

  String encode(MirOp op) {
    switch (op) {
      case NewInstance(storage: .unlessEscaping, :final fields):
        return '(.new $fields)';
      case ReadField(:final receiver, :final field, reference: false):
        return '(.read ${receiver.index} $field)';
      case WriteField(
        :final receiver,
        :final field,
        :final value,
        reference: true,
      ):
        return '(.write ${receiver.index} $field ${value.index})';
      case IntLiteral(:final value):
        return '(.lit (${BigInt.from(value).toUnsigned(64)} : Word))';
      default:
        break;
    }
    final tag = switch (op) {
      NullLiteral() => 1,
      KeepAlive() => 2,
      StaticCall(:final target) when target == initializer => 3,
      StaticCall(target: registerResource, :final signature)
          when signature.references.length == 1 &&
              signature.references.contains(0) =>
        4,
      StaticCall(target: accountExternal) => 5,
      StaticCall(target: settleResources, :final signature)
          when signature.references.length == 2 &&
              signature.references.containsAll([0, 1]) =>
        6,
      Invoke() => 7,
      StaticCall(target: commandError || parseArgument) => 8,
      NewInstance(storage: .heap, fields: 6) => 9,
      WriteField(:final field) => 10 + field,
      _ => atoms.putIfAbsent(op, () => 100 + atoms.length),
    };
    return '(.other $tag ${_values(mirInputs(op))})';
  }

  String dump(MirFunction f) => _leanBlocks(f, encode);
}

Future<void> _scopedCalls(StringBuffer out) async {
  var count = 0;
  final library = await _userMir('test/collection/anchors.dart');
  await _localProjections(out, library);
  for (final f in library.values) {
    if (!f.callees.contains(registerResource)) continue;
    final sample = _RegistrationSite(out, library, f);
    sample.check();
    if (f.blocks.length == 1) sample.repeat();
    count += sample.count;
  }
  if (count < 3) throw StateError('Missing private registrations.');
  _rewrote(count, 'native release at lexical exit');
}

typedef _MirDef = (ValueId, MirOp);

final class _RegistrationSite(
  final StringBuffer out,
  final Map<Declaration, MirFunction> library,
  final MirFunction input,
) {
  late final entry = input.blocks.first;
  late final ds = entry.definitions;
  late final writes = ds
      .map((d) => d.$2)
      .whereType<WriteField>()
      .where((op) => op.reference);
  late final target = writes.firstWhere((op) => op.field == 0).value;
  late final owner = writes.firstWhere((op) => op.field == 2).value;
  late final ctor =
      library[ds
          .map((d) => d.$2)
          .whereType<StaticCall>()
          .firstWhere((op) => op.arguments.firstOrNull == target)
          .target]!;
  late final mir = _ResourceMir(ctor.declaration);
  int count = 0;

  MirFunction _resolve(MirFunction f) {
    final selected = scopeRegistrations({...library, f.declaration: f});
    final result = selected[f.declaration]!;
    verifyMir(result, .libraryOptimization, {
      for (final g in library.values) g.declaration: g.parameters.length,
    }, structured: true);
    if (result == f) throw StateError('Missing rewrite of ${f.declaration}');
    return result;
  }

  void _emit(MirFunction f, MirFunction g, bool correct, {MirFunction? init}) {
    if (correct) count++;
    out.writeln(
      'example : scopes.accepts ${mir.dump(f)} ${mir.dump(g)} '
      '${mir.dump(init ?? ctor)} ${target.index} ${owner.index} = $correct := by decide +kernel',
    );
  }

  void check() {
    final result = _resolve(input);
    _emit(input, result, true);
    _emit(input, input, false);
    final exit = result.blocks.singleWhere((b) => b.end is Return);
    final call = exit.definitions.last.$2 as Invoke;
    final token = call.arguments.single;
    final keep = exit.definitions
        .map((d) => d.$2)
        .whereType<KeepAlive>()
        .firstWhere((op) => op.value == target);
    for (final wrong in [
      _change(result, call, null),
      _change(result, call, Invoke(token, [call.function])),
      _change(result, call, Invoke(call.function, [owner])),
      _change(result, keep, null),
      _change(result, keep, KeepAlive(owner)),
    ]) {
      _emit(input, wrong, false);
    }
    _invalidInputs(result, keep);
  }

  void refuse(MirFunction f, MirFunction proposed) {
    if (scopeRegistrations({...library, f.declaration: f})[f.declaration] !=
        f) {
      throw StateError('Released an unsafe registration.');
    }
    _emit(f, proposed, false);
  }

  void _invalidInputs(MirFunction result, KeepAlive keep) {
    final assigned = writes.firstWhere((op) => op.field == 0);
    final key = writes.firstWhere((op) => op.field == 1);
    final bill = ds
        .map((d) => d.$2)
        .whereType<StaticCall>()
        .firstWhere((op) => op.target == accountExternal);
    final published = ds.firstWhere(
      (d) =>
          d.$2 is StaticCall && (d.$2 as StaticCall).target == registerResource,
    );
    final fresh = ds.firstWhere((d) => d.$1 == target).$2 as NewInstance;
    for (final bad in [
      _change(
        input,
        assigned,
        WriteField(assigned.receiver, assigned.field, target),
      ),
      _change(
        input,
        key,
        WriteField(key.receiver, key.field, owner, reference: true),
      ),
      _change(input, bill, null),
      _change(input, bill, StaticCall(accountExternal, [owner])),
    ]) {
      refuse(bad, result);
    }
    for (final (old, replacement) in <(MirOp, MirOp?)>[
      (fresh, NewInstance(fresh.classTag, fresh.fields, storage: .heap)),
      (keep, null),
      (keep, KeepAlive(owner)),
    ]) {
      refuse(
        _change(input, old, replacement),
        _change(result, old, replacement),
      );
    }
    for (final op in [
      StaticCall(commandError, [owner]),
      StaticCall(parseArgument, [owner, owner]),
      WriteField(owner, 0, target, reference: true),
      KeepAlive(published.$1),
    ]) {
      MirFunction insert(MirFunction f) => _edit(
        f,
        (d) => [if (d.$2 == keep) (ValueId(input.valueLimit), op), d],
      );
      refuse(insert(input), insert(result));
    }
    final write = ctor.blocks.single.definitions.firstWhere(
      (d) => d.$2 is WriteField,
    );
    _emit(
      input,
      result,
      false,
      init: _change(
        ctor,
        write.$2,
        StaticCall(registerResource, [ctor.parameters.first]),
      ),
    );
    final bad = input.withBlocks([
      BasicBlock(
        entry.id,
        entry.parameters,
        entry.definitions,
        Jump(Edge(entry.id, entry.parameters)),
      ),
      ...input.blocks.skip(1),
    ]);
    refuse(bad, result);
  }

  // Issue two new claims after detach using the same callback and key.
  // Each owns a fresh token. Both obligations must survive.
  void repeat() {
    final index = ds.indexWhere(
      (d) =>
          d.$2 is StaticCall && (d.$2 as StaticCall).target == registerResource,
    );
    final stores = ds.sublist(index - 7, index + 2);
    final token = (stores[5].$2 as WriteField).value;
    final bundle = [ds.firstWhere((d) => d.$1 == token), ...stores];
    final last = ds.lastIndexWhere(
      (d) =>
          d.$2 is StaticCall && (d.$2 as StaticCall).target == settleResources,
    );
    var next = input.valueLimit;
    final definitions = ds.take(last + 1).toList();
    for (var i = 0; i < 2; i++) {
      final ids = {for (final (id, _) in bundle) id: ValueId(next++)};
      definitions.addAll([
        for (final (id, op) in bundle)
          (ids[id]!, mapMirInputs(op, (arg) => ids[arg] ?? arg)),
      ]);
    }
    final f = input.withBlocks([
      BasicBlock(entry.id, entry.parameters, [
        ...definitions,
        ...ds.skip(last + 1),
      ], entry.end),
    ]);
    final g = _resolve(f);
    _emit(f, g, true);
    final lastRelease = g.blocks.single.definitions.last.$2;
    _emit(f, _change(g, lastRelease, null), false);
  }
}

/// Decode the three allocations in the source, including intervening
/// operations. The amount being retained comes from the actual record.
Future<int> _registrationTrace(List<String> lines) async {
  final bodies = await _userMir('test/collection/leases.dart');
  final exercise = bodies.values.singleWhere(
    (f) => f.declaration.name.startsWith('exercise<'),
  );
  final start = lines.length;
  for (final body in [exercise, exercise.optimize()]) {
    final literals = <ValueId, int>{}, amounts = <ValueId, int>{};
    final steps = <String>[];
    for (final (id, op) in body.blocks.single.definitions) {
      if (op case IntLiteral(:final value)) literals[id] = value;
      if (op case WriteField(:final receiver, field: 5, :final value)) {
        amounts[receiver] = literals[value]!;
      }
      steps.add(switch (op) {
        StaticCall(target: registerResource, arguments: [final record]) =>
          '.publish ${amounts[record]!}',
        StaticCall(target: accountExternal, arguments: [final amount]) =>
          '.account ${literals[amount]!}',
        _ => '.other',
      });
    }
    final call = steps.indexOf('.account 32');
    void check(List<String> trace, bool ok) {
      lines.add(
        'example : lifetime.charges [32,16,48] $trace = $ok := by decide +kernel',
      );
    }

    check(steps, true);
    check([...steps]..insert(call, '.other'), false);
    check([...steps]..removeAt(call), false);
    check([...steps]..[call] = '.account 16', false);
  }
  return lines.length - start;
}
