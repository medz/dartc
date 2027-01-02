part of '../dartc_optimize.dart';

/// A body that calls can become, and what decides where it does.
final class _Leaf(final MirFunction body) {
  /// The body with those of the functions that it calls, if it can take them
  /// in, and whether that was looked for.
  _Leaf? whole;
  bool isWhole = false;

  /// The callee's parameters already have values at the call site.
  (List<(ValueId, MirOp)>, ValueId) expand(StaticCall call, int offset) {
    final block = body.blocks.single;
    final inputs = _given(body, call.arguments);
    ValueId value(ValueId id) => inputs[id] ?? ValueId(offset + id.index);
    return (
      [
        for (final (id, op) in block.definitions)
          (value(id), op.movedInto(body.declaration, call, value)),
      ],
      value((block.end as Return).value),
    );
  }

  late final int? parameter = switch (body.blocks) {
    [BasicBlock(definitions: [], end: Return(:final value))] =>
      body.parameters.indexOf(value),
    _ => null,
  };

  late final loops = _hasLoop(body);

  /// Whether a call can take long.
  bool get repeats =>
      loops ||
      callsOthers ||
      body.blocks.any((b) => b.definitions.any((d) => d.$2 is CopySpan));

  /// Whether every call runs the same operations, without a call of its own,
  /// unless it fails, and few enough for the time of the call to count.
  late final guarded = straight && _usual.isEmpty && _room <= 64;

  /// A call on just one arm of a test of a library variable. Nothing in
  /// the caller has to be passed until that arm is taken. Allow for setting
  /// up the outer call, another such call and the test.
  late final guardsCall =
      body.blocks.first.end is Branch &&
      body.blocks.first.has(.binding) &&
      _room <= 2 * _callRoom + 1 &&
      !loops &&
      _usual.length == 1 &&
      _usual.single.$2 is StaticCall &&
      !body.blocks.first.has(.call);

  /// Whether the usual path calls only known functions, so the caller
  /// can take over each one's handler.
  late final direct = _usual.every((d) => d.$2 is StaticCall);

  /// The calls of a body that is like a guarded one but for them.
  late final List<(ValueId, Declaration)> onward = [
    if (straight && direct)
      for (final (id, op) in _usual) (id, (op as StaticCall).target),
  ];

  /// Whether the body only chooses the function that runs in its place.
  late final chooses = switch ((body.blocks, _usual)) {
    ([BasicBlock(end: Return(:final value))], [(final id, Invoke())]) =>
      id == value,
    _ => false,
  };

  /// Whether every call takes the same way through the body, unless it fails.
  late final straight =
      !loops &&
      body.blocks.every(
        (b) => b.cold
            ? b.definitions.where((d) => d.$2 is! NullLiteral).length <= 4
            : b.end is! Catch && _continuesOnce(b.end),
      );

  /// Whether [end] leads to at most one block that does more than to choose a
  /// value, or only chooses which one is read.
  bool _continuesOnce(Transfer end) {
    final next = {
      for (final e in end.edges)
        if (!_cold.contains(e.block)) _computing(e.block),
    };
    return next.length <= 1 || next.every((id) => id != null && _reads(id));
  }

  /// Whether the block [id] only computes an address and reads there.
  bool _reads(BlockId id) {
    final BasicBlock(:definitions, :end) = body.blockTable[id]!;
    return end is! Branch &&
        definitions.isNotEmpty &&
        _readPlace(definitions.last.$2) != null &&
        definitions.where((d) => d.$2 is! IntLiteral).length <= 2;
  }

  /// The first block from [id] on that does more than to choose a value, or
  /// null if the body ends before.
  BlockId? _computing(BlockId id) {
    final block = body.blockTable[id]!;
    return switch (block.end) {
      _ when block.definitions.isNotEmpty => id,
      Return() => null,
      Jump(:final edge) => _computing(edge.block),
      Branch() || Catch() || Stop() || Unreachable() => id,
    };
  }

  /// The calls that do not lead to a failure.
  late final _usual = [
    for (final b in body.blocks)
      if (!b.cold)
        for (final (id, op) in b.definitions)
          if (op.effects.calls || op.effects.collects) (id, op),
  ];

  late final _cold = {
    for (final b in body.blocks)
      if (b.cold) b.id,
  };

  /// Whether what a call usually runs takes no more room than the call.
  late final brief = body.blocks.length > 1 && _room <= _callRoom;

  /// The same for the instructions that the body becomes, where some do what
  /// several operations say.
  late final small = _room - _parts <= _callRoom;

  /// Whether it calls nothing and takes no more room than the only [call] of
  /// [caller] and the frame for that. The frame keeps the link, and what lasts
  /// beyond the call with a move and an access at both ends for every two. A
  /// call that ends the caller needs no frame.
  bool replacesFrame(MirFunction caller, ValueId call) {
    if (loops || _usual.isNotEmpty) return false;
    final first = caller.blocks.first, known = {...first.parameters};
    final before = first.definitions.takeWhile((d) => d.$1 != call);
    if (before.length == first.definitions.length ||
        first.end is Return && first.end.inputs.contains(call)) {
      return false;
    }
    known.addAll(before.map((d) => d.$1));
    final kept = {
      for (final (_, op) in first.definitions.skip(before.length + 1))
        ...op.inputs,
      ...first.end.inputs,
      for (final b in caller.blocks.skip(1)) ...[
        ...b.definitions.expand((d) => d.$2.inputs),
        ...b.end.inputs,
      ],
    }.intersection(known);
    return _room <= _callRoom + 3 + 2 * kept.length;
  }

  /// Whether [caller] has no frame unless the body takes the place of [call]:
  /// it ends with every call that usually runs, and the body calls something.
  /// All ways through [caller] would then make a frame.
  bool needsFrameIn(MirFunction caller, ValueId call) {
    if (_usual.isEmpty || caller.blocks.length == 1) return false;
    bool computes((ValueId, MirOp) d) =>
        d.$2 is! IntLiteral && d.$2 is! NullLiteral;
    // Joins can follow each other, and only a loop leads back.
    bool returns(BasicBlock<MirOp> block) => switch (block.end) {
      Return() => true,
      Jump(:final edge) when edge.block.index > block.id.index =>
        switch (caller.blockTable[edge.block]!) {
          final next => !next.definitions.any(computes) && returns(next),
        },
      _ => false,
    };
    for (final b in caller.blocks) {
      if (b.cold) continue;
      var isLast = true;
      for (var i = b.definitions.length - 1; i >= 0; i--) {
        final d = b.definitions[i];
        if (!computes(d)) continue;
        if (d.$1 == call || d.$2.effects.calls || d.$2.effects.collects) {
          if (!isLast || !returns(b)) return false;
        }
        isLast = false;
      }
    }
    return true;
  }

  List<(ValueId, MirOp)> get calling => _usual;

  /// The operations that end the body with what they give. Calls among them
  /// need no frame.
  late final last = {
    for (final b in body.blocks)
      if (b.definitions.lastOrNull case (final id, _)
          when body.returned(b.end) == id)
        id,
  };

  /// The only call that usually runs beside those of [others].
  (ValueId, MirOp)? callBeside(Map<ValueId, MirFunction> others) =>
      _usual.where((d) => !others.containsKey(d.$1)).singleOrNull;

  /// Whether calls that no loop repeats can become the body too: it has no loop
  /// itself, what else it calls are functions, and it adds little.
  late final light =
      !loops &&
      body.blocks.every(
        (b) => b.cold ? b.definitions.length <= 4 : b.end is! Catch,
      ) &&
      _usual.every((d) => d.$2 is StaticCall || d.$2 is Invoke) &&
      growth <= 8;

  /// How many more instructions the body takes than a call of it.
  late final growth =
      _usual.fold(
        _room,
        (sum, d) => switch (d.$2) {
          StaticCall(:final arguments) => sum + 1 + arguments.length,
          Invoke(:final arguments) => sum + 2 + arguments.length,
          _ => sum + 1,
        },
      ) -
      _callRoom;

  late final multiplies = _multiplies(body);

  /// Whether the body usually reads memory, so that it has to check where. One
  /// that only computes can become part of what is around it.
  late final reads = body.blocks.any(
    (b) => !b.cold && b.definitions.any((d) => d.$2.effects.reads.isNotEmpty),
  );

  /// A call loses what the registers for doubles hold, so whoever gets one has
  /// to keep others on the stack.
  late final _callRoom =
      2 + body.parameters.length + (body.signature.returnsDouble ? 1 : 0);

  /// What usually runs. Most literals are part of what reads them.
  late final _room = body.blocks
      .where((b) => !b.cold)
      .fold(
        0,
        (sum, b) =>
            sum +
            b.definitions
                .where((d) => d.$2 is! IntLiteral && d.$2 is! NullLiteral)
                .length +
            (b.end is Branch ? 1 : 0),
      );

  /// How many operations are part of the instructions that read them: an access
  /// to memory scales its index and names no owner, and a comparison reads a
  /// field.
  int get _parts {
    final ops = body.operations, reads = ValueTable<int>(body.valueLimit);
    final taken = ValueSet(body.valueLimit);
    for (final b in body.blocks) {
      for (final (_, op) in b.definitions) {
        final (needs, takes) = switch (op) {
          ReadSpan(:final address, :final index) => ([address], [index]),
          WriteSpan(:final address, :final index, :final value) => (
            [address, value],
            [index],
          ),
          IntBelow() || IntLess() => (op.inputs, op.inputs),
          _ => (op.inputs, const <ValueId>[]),
        };
        reads.count(needs);
        taken.addAll(takes);
      }
      reads.count(b.end.inputs);
    }
    bool isPart(ValueId id, MirOp op) => switch (op) {
      ReadField() => switch (reads[id]) {
        null => true,
        1 => taken.contains(id),
        _ => false,
      },
      IntMultiply(:final right) =>
        reads[id] == null &&
            taken.contains(id) &&
            switch (ops[right]) {
              IntLiteral(value: 2 || 4 || 8) => true,
              _ => false,
            },
      _ => false,
    };
    return [
      for (final b in body.blocks)
        for (final (id, op) in b.definitions)
          if (isPart(id, op)) id,
    ].length;
  }

  /// Whether every call gives a new object that nothing else names.
  late final makes =
      body.has(.object) &&
      switch ([
        for (final b in body.blocks)
          if (b.end case Return(:final value) when failureIn(b) == null) value,
      ]) {
        [final object] when body.blocks.length == 1 || _short =>
          body.operations[object] is NewInstance &&
              body.blocks.every(
                (b) =>
                    (b.end is Return || !b.end.inputs.contains(object)) &&
                    b.definitions.every((d) => _onlyFields(d.$2, object)),
              ),
        _ => false,
      };

  /// Whether what the body returns can be a new object once the calls in it are
  /// their bodies.
  late final mayMake =
      body.has(.call) &&
      body.blocks.any(
        (b) => switch (b.end) {
          Return(:final value) => switch (body.operations[value]) {
            NewInstance() || StaticCall() || null => true,
            _ => false,
          },
          _ => false,
        },
      );

  /// Whether the body can stand where an object is made: it has no loop and
  /// calls only what rarely runs.
  late final _short =
      !loops &&
      body.blocks.every(
        (b) => b.cold
            ? b.definitions.length <= 4
            : b.definitions.every((d) => !d.$2.effects.calls),
      );

  final _users = <int, bool>{};

  /// Whether the body is short and only reads and writes the fields of parameter
  /// [index].
  bool uses(int index) => _users.putIfAbsent(index, () {
    final object = body.parameters[index];
    return _short &&
        body.blocks.every(
          (b) =>
              !b.end.inputs.contains(object) &&
              b.definitions.every((d) => _onlyFields(d.$2, object)),
        );
  });

  late final calls = body.blocks.any(
    (b) => b.definitions.any((d) => d.$2.effects.calls),
  );

  /// Whether it calls something other than what reports a failure.
  bool get callsOthers => _usual.any((d) => d.$2.effects.calls);

  /// The fields that the body writes, each with the parameter that has it.
  late final writes = [
    for (final b in body.blocks)
      for (final (_, op) in b.definitions)
        if (op case WriteField(:final receiver, :final field))
          if (body.parameters.indexOf(receiver) case final index
              when index >= 0)
            (index, field),
  ];

  final _resumed = <int, _Resumed?>{};

  /// The only call that usually runs, if that resumes the activation in a
  /// `field` of parameter [index].
  _Resumed? resumed(int index) => _resumed.putIfAbsent(index, () {
    final object = body.parameters[index];
    final ops = body.operations;
    final calls = [
      for (final d in _usual)
        if (d.$2.effects.calls) d,
    ];
    if (calls case [(final call, Invoke(:final function, :final arguments))]) {
      if ((ops[function], ops[arguments.first])
          case (
            ReadField(field: 0, :final receiver),
            ReadField(receiver: final holder, :final field),
          )
          when receiver == arguments.first && holder == object) {
        return _Resumed(field, call);
      }
    }
    return null;
  });

  /// The body with that of [target] in place of [call], which resumes it. It
  /// calls nothing, so it throws nothing either.
  MirFunction resuming(ValueId call, Declaration target, _Leaf resumed) =>
      _moveBodies(
        body.withBlocks([
          for (final b in body.blocks)
            BasicBlock(
              b.id,
              b.parameters,
              [
                for (final (id, op) in b.definitions)
                  (
                    id,
                    id == call && op is Invoke
                        ? StaticCall(
                            target,
                            op.arguments,
                            signature: op.signature,
                            line: op.line,
                          )
                        : op,
                  ),
              ],
              switch (b.end) {
                Catch(call: final caught, :final next) when caught == call =>
                  Jump(next),
                final end => end,
              },
              cold: b.cold,
            ),
        ]),
        {call: resumed.body},
      );

  static bool _onlyFields(MirOp op, ValueId object) => switch (op) {
    ReadField() || IsNull() => true,
    WriteField(:final value) => value != object,
    _ => !op.inputs.contains(object),
  };

  /// About how many instructions the body has, one for each control transfer.
  late final cost =
      body.blocks.length +
      _size(
        [for (final b in body.blocks) ...b.definitions],
        passed: [for (final b in body.blocks) ...b.end.inputs],
      );
}

/// Whether a way can lead back in [body]: each loop has an edge to a number that
/// is no higher.
bool _hasLoop(MirFunction body) =>
    body.blocks.any((b) => b.end.edges.any((e) => e.block.index <= b.id.index));

/// The call that resumes an activation, and the field of a parameter that has
/// the activation.
final class _Resumed(final int field, final ValueId call);

/// What [definitions] cost, one for each, three for the choice of a function
/// or an object from a table and for an object, which is a call that all values
/// have to live across, and none for a record, whose fields are values
/// of their own, or for the high half of a product if the low one is there too.
/// A small number to add, to mask with, to compare with or to shift by is part
/// of the instruction that reads it, unless it is also [passed] on. So is the
/// mask of 32 bits, which hardly anything else reads.
int _size(
  List<(ValueId, MirOp)> definitions, {
  Iterable<ValueId> passed = const [],
}) {
  final small = {
    for (final (id, op) in definitions)
      if (op case IntLiteral(:final value)
          when value.bitLength <= 12 || value == _low)
        id,
  }..removeAll(passed);
  var size = definitions.length;
  for (final (_, op) in definitions) {
    switch (op) {
      case SelectedFunction() || SelectedConstant() || NewInstance():
        size += 2;
      case ConstructRecord():
        size--;
      default:
    }
    if (op is IntMultiplyHigh) {
      for (final (_, o) in definitions) {
        if (o is IntMultiply && o.left == op.left && o.right == op.right) {
          size--;
          break;
        }
      }
    }
    small.removeAll(switch (op) {
      IntAdd(:final left) ||
      IntSubtract(:final left) ||
      IntAnd(:final left) ||
      IntXor(:final left) ||
      IntLess(:final left) ||
      IntBelow(:final left) ||
      WordEquals(:final left) ||
      IntShiftLeft(:final left) ||
      IntShiftRight(:final left) ||
      IntRotateRight32(:final left) => [left],
      ReadSpan(:final address) => [address],
      WriteSpan(:final address, :final value) => [address, value],
      _ => op.inputs,
    });
  }
  return size - small.length;
}
