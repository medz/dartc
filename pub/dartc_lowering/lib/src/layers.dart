part of '../dartc_lowering.dart';

/// In a uniform construction every child is a fresh result of the same
/// operation at the preceding depth. All writes target the current node.
/// No code can observe the order in which different nodes are created.
final class _Layers(final int tag, final int fields) {
  int get width => heapFormat.allocationSize(fields);

  // At least two children double the extent at each step. Stop before
  // multiplying if the next level would exceed the reservation.
  int? bytes(int depth) {
    var size = width;
    final maximum = (heapFormat.reservationBytes - width) ~/ fields;
    for (var i = 0; i < depth; i++) {
      if (size > maximum) return null;
      size = size * fields + width;
    }
    return size;
  }

  static _Layers? recognize(MirFunction body) {
    if (body.parameters.length != 1 ||
        !body.signature.returnsReference ||
        body.signature.carriesRecords ||
        body.signature.references.isNotEmpty ||
        body.signature.doubles.isNotEmpty) {
      return null;
    }
    final rank = body.parameters.single;
    final blocks = {for (final block in body.blocks) block.id: block};
    (BasicBlock<MirOp>, BasicBlock<MirOp>)? split(
      BasicBlock<MirOp> block,
      int n,
    ) {
      if ((block.definitions, block.end)
          case (
            [
              (final c, IntLiteral(:final value)),
              (final test, WordEquals(:final left, :final right)),
            ],
            Branch(:final condition, :final yes, :final no),
          )
          when value == n &&
              left == rank &&
              right == c &&
              test == condition &&
              yes.arguments.isEmpty &&
              no.arguments.isEmpty) {
        return (blocks[yes.block]!, blocks[no.block]!);
      }
      return null;
    }

    final first = split(body.blocks.first, 0);
    if (first == null) return null;
    final (base, remaining) = first;
    final level = split(remaining, 1);
    final step = level?.$2 ?? remaining;
    for (final (_, op) in base.definitions) {
      if (op
          case NewInstance(classTag: final tag?, :final fields, storage: .heap)
          when fields >= 2) {
        final plan = _Layers(tag, fields);
        bool matches(BasicBlock<MirOp> b, _Construction arm) {
          final returned = _armResult(b, blocks);
          return returned != null &&
              plan._matches(b, arm, body.declaration, rank, returned);
        }

        if (matches(base, .leaf) &&
            matches(step, .recursive) &&
            (level == null || matches(level.$1, .expanded))) {
          return plan;
        }
        return null;
      }
    }
    return null;
  }

  static bool _returns(BasicBlock<MirOp> b) =>
      b.definitions.isEmpty &&
      b.parameters.length == 1 &&
      b.end is Return &&
      (b.end as Return).value == b.parameters.single;

  // The expanded arm has already substituted the base arm at every
  // recursive site. Check those leaves and the parent's field order too.
  bool _matches(
    BasicBlock<MirOp> b,
    _Construction arm,
    Declaration self,
    ValueId rank,
    ValueId result,
  ) {
    final ones = <ValueId>{}, preceding = <ValueId>{}, zeros = <ValueId>{};
    final nodes = <ValueId>[];
    final root = arm == _Construction.leaf ? 0 : fields;
    var filled = fields;
    for (final (id, op) in b.definitions) {
      switch (op) {
        case NullLiteral():
          zeros.add(id);
        case IntLiteral(value: 1):
          ones.add(id);
        case IntSubtract(:final left, :final right)
            when left == rank && ones.contains(right):
          preceding.add(id);
        case StaticCall(:final target, arguments: [final n])
            when arm == _Construction.recursive &&
                target == self &&
                preceding.contains(n) &&
                nodes.length < root:
          nodes.add(id);
        case NewInstance(:final classTag, fields: final size, storage: .heap)
            when classTag == tag &&
                size == fields &&
                filled == fields &&
                nodes.length <= root &&
                (arm != _Construction.recursive || nodes.length == root):
          nodes.add(id);
          filled = 0;
        case WriteField(
              :final receiver,
              :final field,
              :final value,
              reference: true,
            )
            when filled < fields && field == filled && receiver == nodes.last:
          if (nodes.length <= fields) {
            if (!zeros.contains(value)) return false;
          } else if (value != nodes[field]) {
            return false;
          }
          filled++;
        default:
          return false;
      }
    }
    return nodes.length == root + 1 && filled == fields && result == nodes.last;
  }
}

enum _Construction() {
  leaf,
  recursive,
  expanded,
}

extension on _Layers {
  // Make all leaves first. A contiguous group of children then gets
  // one parent at the opposite end of the range. The only node left
  // when the two cursors meet is the root.
  LirFunction build(MirFunction body) {
    final f = WordBuilder(body.declaration);
    final entry = f.block(2);
    final [depth, base] = entry.parameters;
    final tagWord = entry.number(tag), nil = entry.number(0);
    final (setup, n) = _leaves(f, entry, depth);
    final end = setup.add(
      AddI64(base, setup.add(MulI64(n, setup.number(width)))),
    );
    final leaves = f.block(1),
        pivot = f.block(),
        parent = f.block(2),
        done = f.block(1);
    setup.end = Jump(leaves.edge([base]));
    final at = leaves.parameters.single;
    leaves.add(StoreWord(at, tagWord, .word));
    for (var i = 0; i < fields; i++) {
      leaves.add(StoreWord(at, nil, .word, heapFormat.offsetOf(i)));
    }
    final next = leaves.offset(at, width);
    leaves.end = Branch(
      leaves.add(EqualI64(next, end)),
      pivot.edge(),
      leaves.edge([next]),
    );
    final last = pivot.offset(end, -width);
    pivot.end = Branch(
      pivot.add(EqualI64(base, last)),
      done.edge([base]),
      parent.edge([base, last]),
    );
    final [child, tail] = parent.parameters;
    final root = parent.offset(tail, width);
    parent.add(StoreWord(root, tagWord, .word));
    for (var i = 0; i < fields; i++) {
      final value = i == 0 ? child : parent.offset(child, i * width);
      parent.add(StoreWord(root, value, .word, heapFormat.offsetOf(i)));
    }
    final following = parent.offset(child, fields * width);
    parent.end = Branch(
      parent.add(EqualI64(following, root)),
      done.edge([root]),
      parent.edge([following, root]),
    );
    done.end = Return(done.parameters.single);
    return f.finish(signature: body.signature);
  }

  (WordBlock, ValueId) _leaves(WordBuilder f, WordBlock entry, ValueId depth) {
    final one = entry.number(1);
    if (fields & (fields - 1) == 0) {
      final power = fields.bitLength - 1;
      final bits = power == 1
          ? depth
          : entry.add(MulI64(depth, entry.number(power)));
      return (entry, entry.add(ShiftLeftI64(one, bits)));
    }
    final test = f.block(2), step = f.block(), exit = f.block();
    entry.end = Jump(test.edge([depth, one]));
    final [n, size] = test.parameters;
    test.end = Branch(n, step.edge(), exit.edge());
    final next = step.add(MulI64(size, step.number(fields)));
    step.end = Jump(test.edge([step.offset(n, -1), next]));
    return (exit, size);
  }
}

ValueId? _armResult(
  BasicBlock<MirOp> b,
  Map<BlockId, BasicBlock<MirOp>> blocks,
) => switch (b.end) {
  Return(:final value) => value,
  Jump(edge: Edge(:final block, arguments: [final v]))
      when _Layers._returns(blocks[block]!) =>
    v,
  _ => null,
};
