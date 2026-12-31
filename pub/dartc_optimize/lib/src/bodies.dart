part of '../dartc_optimize.dart';

/// Puts the blocks of [bodies] in place of the calls with those results. The
/// block of a call ends there, and what follows it receives the result. The
/// blocks are numbered again in order, so that still only a back edge leads
/// to an earlier or equal number. No edge takes a record, so each of its
/// lanes goes on by itself. An inner call without a handler inherits the
/// handler of the call it replaces.
MirFunction _moveBodies(
  MirFunction function,
  Map<ValueId, MirFunction> bodies,
) {
  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blockLimit, nextValue = function.valueLimit;
  for (final block in function.blocks) {
    if (!block.names || !block.definitions.any((d) => bodies[d.$1] != null)) {
      blocks.add(block);
      continue;
    }
    final caught = block.end;
    var id = block.id, parameters = block.parameters;
    var definitions = <(ValueId, MirOp)>[];
    void end(Transfer transfer) => blocks.add(
      BasicBlock(id, parameters, definitions, transfer, cold: block.cold),
    );

    for (final (result, op) in block.definitions) {
      final body = bodies[result];
      if (body == null) {
        definitions.add((result, op));
        continue;
      }
      final offset = nextValue, first = nextBlock;
      nextValue += body.valueLimit;
      nextBlock += body.blockLimit + 1;
      final call = op as StaticCall, inputs = _given(body, call.arguments);
      ValueId value(ValueId v) => inputs[v] ?? ValueId(offset + v.index);
      BlockId label(BlockId b) => BlockId(first + b.index);
      final rest = BlockId(nextBlock - 1);
      final lanes = body.signature.resultLanes.length;
      end(Jump(Edge(label(body.blocks.first.id))));
      for (final b in body.blocks) {
        final given = [
          if (b.end case Return(value: final v))
            for (var i = 0; i < lanes; i++)
              (ValueId(nextValue++), ProjectRecord(value(v), i)),
        ];
        final copy = BasicBlock<MirOp>(
          label(b.id),
          b == body.blocks.first ? const [] : b.parameters.map(value),
          [..._moved(b.definitions, value, body.declaration, call), ...given],
          switch (b.end) {
            Return(value: final v) => Jump(
              Edge(
                rest,
                lanes == 0 ? [value(v)] : [for (final (v, _) in given) v],
              ),
            ),
            final transfer => mapTransfer(transfer, value, label),
          },
          cold: b.cold || block.cold,
        );
        if (caught is Catch && caught.call == result) {
          nextBlock = _protectInner(blocks, copy, caught.handler, nextBlock);
        } else {
          blocks.add(copy);
        }
      }
      id = rest;
      parameters = lanes == 0
          ? [result]
          : [for (var i = 0; i < lanes; i++) ValueId(nextValue++)];
      definitions = [if (lanes != 0) (result, ConstructRecord(parameters))];
    }
    end(
      caught is Catch && bodies.containsKey(caught.call)
          ? Jump(caught.next)
          : caught,
    );
  }
  // Nothing follows a call to a body that never returns.
  return function.withBlocks(_numbered(_reachable(blocks)));
}

/// [definitions] of a body of [callee], with the values that [value] gives,
/// once that body takes the place of [call].
List<(ValueId, MirOp)> _moved(
  Iterable<(ValueId, MirOp)> definitions,
  ValueId Function(ValueId) value,
  Declaration callee,
  MirOp call,
) => [
  for (final (id, op) in definitions)
    (value(id), op.withInputs(value).movedInto(callee, call)),
];

/// A handler of the caller covers every call not already caught in the
/// callee. Each needs its own landing place, even for the same handler.
int _protectInner(
  List<BasicBlock<MirOp>> blocks,
  BasicBlock<MirOp> body,
  Edge handler,
  int next,
) {
  var start = 0, id = body.id;
  var parameters = body.parameters;
  for (final (i, (v, op)) in body.definitions.indexed) {
    if (body.catches(v) ||
        op is! StaticCall && op is! Invoke ||
        op is StaticCall && op.writes?.reads != null) {
      continue;
    }
    final after = BlockId(next++), landing = BlockId(next++);
    blocks.add(
      BasicBlock(
        id,
        parameters,
        body.definitions.sublist(start, i + 1),
        Catch(v, Edge(after), Edge(landing)),
        cold: body.cold,
      ),
    );
    blocks.add(
      BasicBlock(landing, const [], const [], Jump(handler), cold: true),
    );
    id = after;
    start = i + 1;
    parameters = const [];
  }
  blocks.add(
    start == 0
        ? body
        : body.changed(
            id: id,
            parameters: parameters,
            definitions: body.definitions.skip(start),
            // A call that never returns now ends the preceding block.
            end: body.end is Stop && start == body.definitions.length
                ? Unreachable()
                : body.end,
          ),
  );
  return next;
}

/// What a call with [arguments] gives each parameter of [body].
ValueTable<ValueId> _given(MirFunction body, List<ValueId> arguments) {
  final given = ValueTable<ValueId>(body.valueLimit);
  for (final (i, p) in body.parameters.indexed) {
    given[p] = arguments[i];
  }
  return given;
}

/// [blocks] by the numbers of their places.
List<BasicBlock<MirOp>> _numbered(List<BasicBlock<MirOp>> blocks) {
  var inOrder = true;
  final order = BlockTable<BlockId>();
  for (final (i, b) in blocks.indexed) {
    inOrder &= b.id.index == i;
    order[b.id] = BlockId(i);
  }
  if (inOrder) return blocks;
  return [
    for (final b in blocks)
      b.changed(
        id: order[b.id]!,
        end: mapTransfer(b.end, (v) => v, (id) => order[id]!),
      ),
  ];
}

/// [body] with its values numbered from zero on without gaps. What takes values
/// away leaves their numbers free, and a limit on the size of a body counts
/// numbers.
MirFunction numberValues(MirFunction body) {
  final names = ValueTable<ValueId>(body.valueLimit);
  var next = 0;
  for (final b in body.blocks) {
    for (final v in b.parameters) {
      names[v] = ValueId(next++);
    }
    for (final (v, _) in b.definitions) {
      names[v] = ValueId(next++);
    }
  }
  if (body.valueLimit == next) return body;
  ValueId use(ValueId v) => names[v]!;
  return body.withBlocks([
    for (final b in body.blocks)
      b.changed(
        parameters: b.parameters.map(use),
        definitions: [
          for (final (v, op) in b.definitions) (use(v), op.withInputs(use)),
        ],
        end: mapTransfer(b.end, use),
      ),
  ]);
}
