part of '../dartc_optimize.dart';

/// Values that get several definitions. They are fields of an object until it
/// is clear which definition is behind each reader.
final class _Slots(final MirFunction _body) {
  late var next = _body.valueLimit;
  final _slots = <ValueId, int>{};
  late final _object = ValueId(next++);

  Iterable<ValueId> get all => _slots.keys;

  void add(ValueId v) => _slots[v] ??= _slots.length;

  static Iterable<ValueId> definedBy(BasicBlock<MirOp> block) =>
      block.parameters.followedBy(block.definitions.map((d) => d.$1));

  /// The function of [blocks], in which each reader has one definition again.
  MirFunction settle(List<BasicBlock<MirOp>> blocks) {
    final BasicBlock(:definitions) = blocks.first;
    blocks.first = blocks.first.changed(
      definitions: [
        (_object, NewInstance(null, _slots.length)),
        ...definitions,
      ],
    );
    return _CaptureFlow(_body.withBlocks(_reachable(blocks)), {
      _object,
    }).promote();
  }
}

/// What the values of the function are called in one block.
final class _Names(final _Slots _values) {
  final _names = <ValueId, ValueId>{};
  final _read = <(ValueId, MirOp)>[];

  void keep(Iterable<ValueId> values) => bind(values, values.toList());

  void rename(Iterable<ValueId> values) =>
      bind(values, [for (final _ in values) ValueId(_values.next++)]);

  void bind(Iterable<ValueId> values, List<ValueId> names) {
    for (final (i, v) in values.indexed) {
      _names[v] = names[i];
    }
  }

  ValueId use(ValueId v) => _names[v] ??= switch (_values._slots[v]) {
    final slot? => () {
      final read = ValueId(_values.next++);
      _read.add((read, ReadField(_values._object, slot)));
      return read;
    }(),
    null => v,
  };

  /// A block of the definitions of [parts] that tells what it defines.
  BasicBlock<MirOp> block(
    BlockId id,
    Iterable<ValueId> parameters,
    List<BasicBlock<MirOp>> parts,
    Transfer Function(ValueId Function(ValueId)) end, {
    required bool cold,
  }) {
    final definitions = [
      for (final part in parts)
        for (final (v, op) in part.definitions) (use(v), op.withInputs(use)),
    ];
    final transfer = end(use);
    return BasicBlock(
      id,
      parameters,
      [
        ..._read,
        ...definitions,
        for (final part in parts)
          for (final v in _Slots.definedBy(part))
            if (_values._slots[v] case final slot?)
              (
                ValueId(_values.next++),
                WriteField(_values._object, slot, use(v)),
              ),
      ],
      transfer,
      cold: cold,
    );
  }
}

/// Numbers the blocks so that only the ways back to a loop go down.
MirFunction _inOrder(MirFunction body) {
  final order = body.dominators.order;
  final numbers = {for (final (i, id) in order.indexed) id: BlockId(i)};
  final blocks = body.blockTable;
  return body.withBlocks([
    for (final id in order)
      BasicBlock(
        numbers[id]!,
        blocks[id]!.parameters,
        blocks[id]!.definitions,
        blocks[id]!.end.mapEdges((e) => Edge(numbers[e.block]!, e.arguments)),
        cold: blocks[id]!.cold,
      ),
  ]);
}
