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
    final blocks = body.indexBlocks();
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

extension on _Lowering {
  // Each group of children gets a parent at the opposite end of the range.
  // The only node left when the two cursors meet is the root.
  void _layers(_Layers shape) {
    final _Layers(:tag, :fields, :width) = shape;
    final [depth, base] = _entry(2);
    final tagWord = _number(tag), nil = _number(0);
    final count = _leaves(fields, depth);
    final end = _add(AddI64(base, _add(MulI64(count, _number(width)))));
    final leaves = _label(),
        pivot = _label(),
        parent = _label(),
        done = _label();
    final at = _fresh();
    _split(Jump(Edge(leaves, [base])), leaves, [at]);
    _add(InitializeWord(at, tagWord));
    for (var i = 0; i < fields; i++) {
      _add(InitializeWord(at, nil, heapFormat.offsetOf(i)));
    }
    final next = _offset(at, width);
    _split(
      Branch(_add(EqualI64(next, end)), Edge(pivot), Edge(leaves, [next])),
      pivot,
      const [],
    );
    final last = _offset(end, -width);
    final child = _fresh(), tail = _fresh();
    _split(
      Branch(
        _add(EqualI64(base, last)),
        Edge(done, [base]),
        Edge(parent, [base, last]),
      ),
      parent,
      [child, tail],
    );
    final root = _offset(tail, width);
    _add(StoreWord(root, tagWord, .word));
    for (var i = 0; i < fields; i++) {
      final value = i == 0 ? child : _offset(child, i * width);
      _add(StoreWord(root, value, .word, heapFormat.offsetOf(i)));
    }
    final following = _offset(child, fields * width), result = _fresh();
    _split(
      Branch(
        _add(EqualI64(following, root)),
        Edge(done, [root]),
        Edge(parent, [following, root]),
      ),
      done,
      [result],
    );
    _end(Return(result));
  }

  ValueId _leaves(int fields, ValueId depth) {
    final one = _number(1);
    if (fields & (fields - 1) == 0) {
      final power = fields.bitLength - 1;
      final bits = power == 1 ? depth : _add(MulI64(depth, _number(power)));
      return _add(ShiftLeftI64(one, bits));
    }
    final test = _label(), step = _label(), exit = _label();
    final n = _fresh(), size = _fresh();
    _split(Jump(Edge(test, [depth, one])), test, [n, size]);
    _split(Branch(n, Edge(step), Edge(exit)), step, const []);
    final next = _add(MulI64(size, _number(fields)));
    _split(Jump(Edge(test, [_offset(n, -1), next])), exit, const []);
    return size;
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
