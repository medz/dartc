part of '../dartc_optimize.dart';

/// Puts the blocks of [bodies] in place of the calls with those results. The
/// block of a call ends there, and what follows it receives the result. The
/// blocks are numbered again in order, so that still only a back edge leads
/// to an earlier or equal number. No edge takes a record, so each of its
/// lanes goes on by itself. What a body in the place of a call with a handler
/// calls gets that handler.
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
      final inputs = _given(body, (op as StaticCall).arguments);
      ValueId value(ValueId v) => inputs[v] ?? ValueId(offset + v.index);
      BlockId label(BlockId b) => BlockId(first + b.index);
      final rest = BlockId(nextBlock - 1);
      final handler = switch (block.end) {
        Catch(:final call, :final handler) when call == result => handler,
        _ => null,
      };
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
        final moved = BasicBlock(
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
        );
        _addHandled(blocks, moved, handler, () => BlockId(nextBlock++));
      }
      id = rest;
      parameters = lanes == 0
          ? [result]
          : [for (var i = 0; i < lanes; i++) ValueId(nextValue++)];
      definitions = [if (lanes != 0) (result, ConstructRecord(parameters))];
    }
    end(switch (block.end) {
      // The body is in place of the call.
      Catch(:final call, :final next) when bodies[call] != null => Jump(next),
      final other => other,
    });
  }
  // Nothing follows a call to a body that never returns.
  return function.withBlocks(_numbered(_reachable(blocks)));
}

/// Adds [block] to [blocks], where a throw in any of its calls leads to
/// [handler], if there is one, unless the call has its own. Each such call ends
/// a block, and nothing else may enter the places that it leads to, whose
/// numbers come from [fresh].
void _addHandled(
  List<BasicBlock<MirOp>> blocks,
  BasicBlock<MirOp> block,
  Edge? handler,
  BlockId Function() fresh,
) {
  if (handler == null) return blocks.add(block);
  final definitions = block.definitions;
  var rest = block, from = 0;
  for (var i = 0; i < definitions.length; i++) {
    final (value, op) = definitions[i];
    if (op is! StaticCall && op is! Invoke || block.catches(value)) continue;
    final next = fresh(), landing = fresh();
    blocks
      ..add(
        rest.changed(
          definitions: definitions.sublist(from, i + 1),
          end: Catch(value, Edge(next), Edge(landing)),
        ),
      )
      ..add(BasicBlock(landing, const [], const [], Jump(handler), cold: true));
    from = i + 1;
    rest = BasicBlock(
      next,
      const [],
      definitions.sublist(from),
      // What never returns is in the block before.
      block.end is Stop && from == definitions.length
          ? Unreachable()
          : block.end,
      cold: block.cold,
    );
  }
  blocks.add(rest);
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
