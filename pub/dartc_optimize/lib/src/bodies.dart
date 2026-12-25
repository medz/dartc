part of '../dartc_optimize.dart';

/// Puts the blocks of [bodies] in place of the calls with those results. The
/// block of a call ends there, and what follows it receives the result. The
/// blocks are numbered again in order, so that still only a back edge leads
/// to an earlier or equal number. No edge takes a record, so each of its
/// lanes goes on by itself.
MirFunction _moveBodies(
  MirFunction function,
  Map<ValueId, MirFunction> bodies,
) {
  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blockLimit, nextValue = function.valueLimit;
  for (final block in function.blocks) {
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
      final inputs = Map.fromIterables(
        body.parameters,
        (op as StaticCall).arguments,
      );
      ValueId value(ValueId v) => inputs[v] ?? ValueId(offset + v.index);
      BlockId label(BlockId b) => BlockId(first + b.index);
      final rest = BlockId(nextBlock - 1);
      final lanes = body.signature.returnsLanes
          ? body.signature.resultLanes.length
          : 0;
      end(Jump(Edge(label(body.blocks.first.id))));
      for (final b in body.blocks) {
        final given = [
          if (b.end case Return(value: final v))
            for (var i = 0; i < lanes; i++)
              (ValueId(nextValue++), ProjectRecord(value(v), i)),
        ];
        blocks.add(
          BasicBlock(
            label(b.id),
            b == body.blocks.first ? const [] : b.parameters.map(value),
            [
              for (final (v, op) in b.definitions)
                (value(v), op.withInputs(value)),
              ...given,
            ],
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
          ),
        );
      }
      id = rest;
      parameters = lanes == 0
          ? [result]
          : [for (var i = 0; i < lanes; i++) ValueId(nextValue++)];
      definitions = [if (lanes != 0) (result, ConstructRecord(parameters))];
    }
    end(block.end);
  }
  // Nothing follows a call to a body that never returns.
  return function.withBlocks(_numbered(_reachable(blocks)));
}

/// [blocks] by the numbers of their places.
List<BasicBlock<MirOp>> _numbered(List<BasicBlock<MirOp>> blocks) {
  final order = {for (final (i, b) in blocks.indexed) b.id: BlockId(i)};
  return [
    for (final b in blocks)
      BasicBlock(
        order[b.id]!,
        b.parameters,
        b.definitions,
        mapTransfer(b.end, (v) => v, (id) => order[id]!),
        cold: b.cold,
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
