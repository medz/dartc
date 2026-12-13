part of '../dartc_optimize.dart';

/// Turns a function whose calls to itself are only returned in a field of
/// an object made right after the call into a loop. Where the call was, the
/// object is made and linked into the field left open by the object made
/// before, and the loop goes on with the call's arguments; a return writes
/// its value into the open field instead. A holder made on entry takes the
/// first object, which the function returns. No object is reachable before
/// the function returns, so the order they are made in cannot be observed,
/// and the loop takes no stack.
MirFunction constructInLoops(MirFunction body) {
  final found = _constructedCalls(body);
  if (found == null) return body;
  final (:calls, :field, :object) = found;
  if (object case NewInstance(:final classTag?, :final fields)
      when calls.length == 1) {
    final result = _chain(body, calls.keys.single, classTag, fields, field);
    if (result != null) return result;
  }
  var next = body.valueLimit;
  ValueId fresh() => ValueId(next++);
  final first = body.blocks.first.id;
  final entry = BlockId(
    body.blocks.map((b) => b.id.index).reduce((a, b) => a > b ? a : b) + 1,
  );
  final parameters = [for (final _ in body.parameters) fresh()];
  final holder = fresh();
  Edge carry(Edge edge, ValueId carried, ValueId hole) =>
      Edge(edge.block, [...edge.arguments, carried, hole]);
  final blocks = <BasicBlock<MirOp>>[
    BasicBlock(entry, parameters, [
      (holder, object),
    ], Jump(Edge(first, [...parameters, holder, holder]))),
  ];
  for (final block in body.blocks) {
    final (carried, hole) = (fresh(), fresh());
    final definitions = <(ValueId, MirOp)>[];
    void link(ValueId value) => definitions.add((
      fresh(),
      WriteField(hole, field, value, reference: true),
    ));
    final Transfer end;
    if (calls[block.id] case (:final call, :final made, :final arguments)) {
      for (final (id, op) in block.definitions) {
        if (id == call || op is WriteField && op.value == call) continue;
        definitions.add((id, op));
      }
      link(made);
      end = Jump(Edge(first, [...arguments, carried, made]));
    } else {
      definitions.addAll(block.definitions);
      end = switch (block.end) {
        Return(:final value) => () {
          link(value);
          final result = fresh();
          definitions.add((result, ReadField(carried, field, reference: true)));
          return Return(result);
        }(),
        Jump(:final edge) => Jump(carry(edge, carried, hole)),
        Branch(:final condition, :final yes, :final no) => Branch(
          condition,
          carry(yes, carried, hole),
          carry(no, carried, hole),
        ),
      };
    }
    blocks.add(
      BasicBlock(
        block.id,
        [...block.parameters, carried, hole],
        definitions,
        end,
      ),
    );
  }
  return body.withBlocks(blocks);
}

/// The blocks that return an object made right after a call to the function
/// itself, holding the call's result in one field, with the call, the
/// object and the call's arguments; the field, the same in each; and the
/// object's operation. Null unless every call to itself is one of them.
({
  Map<BlockId, ({ValueId call, ValueId made, List<ValueId> arguments})> calls,
  int field,
  MirOp object,
})?
_constructedCalls(MirFunction body) {
  final signature = body.signature;
  if (signature.carriesRecords ||
      !signature.returnsReference ||
      _makesFrameStorage(body)) {
    return null;
  }
  final self = body.declaration;
  final uses = <ValueId, int>{};
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      for (final input in mirInputs(op)) {
        uses[input] = (uses[input] ?? 0) + 1;
      }
    }
  }
  final returning = _Returns(body);
  final calls =
      <BlockId, ({ValueId call, ValueId made, List<ValueId> arguments})>{};
  int? field;
  MirOp? object;
  var selfCalls = 0;
  for (final block in body.blocks) {
    final definitions = block.definitions;
    final at = definitions.indexWhere(
      (d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == self,
    );
    if (at < 0) continue;
    selfCalls += definitions
        .where((d) => d.$2 is StaticCall && (d.$2 as StaticCall).target == self)
        .length;
    final (call, callOp as StaticCall) = definitions[at];
    final rest = definitions.sublist(at + 1);
    if (rest.isEmpty || uses[call] != 1) return null;
    final (made, makeOp) = rest.first;
    if (makeOp case NewInstance(storage: .heap)) {
    } else {
      return null;
    }
    final returned = returning.value(block.end);
    if (returned != made) return null;
    final into = _openField(rest.skip(1), made, call, uses);
    if (into == null || (field != null && field != into)) return null;
    field = into;
    object ??= makeOp;
    calls[block.id] = (call: call, made: made, arguments: callOp.arguments);
  }
  if (calls.isEmpty || selfCalls != calls.length) return null;
  return (calls: calls, field: field!, object: object!);
}

/// The field of [made] that the last store of [call] writes, when what
/// follows the object's making only writes its fields or makes unused
/// literals and no later store overwrites that field.
int? _openField(
  Iterable<(ValueId, MirOp)> following,
  ValueId made,
  ValueId call,
  Map<ValueId, int> uses,
) {
  int? into;
  for (final (id, op) in following) {
    if (op case WriteField(:final receiver, :final value, field: final i)
        when receiver == made) {
      if (value == call) {
        into = i;
      } else if (i == into) {
        return null;
      }
    } else if (op is! IntLiteral && op is! NullLiteral || uses[id] != null) {
      return null;
    }
  }
  return into;
}

/// A pure descending recursion can build in return order. Its link then
/// always belongs to the newest object, even across a collection.
MirFunction? _chain(
  MirFunction body,
  BlockId recursive,
  int tag,
  int fields,
  int link,
) {
  final entry = body.blocks.first;
  if (entry.parameters.length != 1 ||
      body.signature.references.isNotEmpty ||
      body.signature.doubles.isNotEmpty) {
    return null;
  }
  final n = entry.parameters.single;
  if ((entry.definitions, entry.end)
      case (
        [
          (final zero, IntLiteral(value: 0)),
          (final test, WordEquals(:final left, :final right)),
        ],
        Branch(:final condition, :final yes, :final no),
      )
      when condition == test &&
          no.block == recursive &&
          (left == n && right == zero || right == n && left == zero)) {
    final base = body.blocks.firstWhere((b) => b.id == yes.block);
    final step = body.blocks.firstWhere((b) => b.id == recursive);
    final returns = _Returns(body);
    if (base.parameters.isNotEmpty ||
        step.parameters.isNotEmpty ||
        base.definitions.length != 1 ||
        base.definitions.single.$2 is! NullLiteral ||
        returns.value(base.end) != base.definitions.single.$1) {
      return null;
    }
    if (step.definitions
        case [
          (final one, IntLiteral(value: 1)),
          (final smaller, IntSubtract(left: final a, right: final b)),
          (final tail, StaticCall(:final target, arguments: [final argument])),
          (final made, NewInstance(storage: .heap)),
          ...final stores,
        ]
        when a == n &&
            b == one &&
            target == body.declaration &&
            argument == smaller &&
            returns.value(step.end) == made) {
      final words = _fields(stores, fields, link, made, n, tail, {
        zero: 0,
        one: 1,
      });
      if (words == null) return null;
      return body.withBlocks([
        BasicBlock(
          entry.id,
          [n],
          [(made, NewChain(n, tag, link, words))],
          Return(made),
        ),
      ]);
    }
  }
  return null;
}

List<int?>? _fields(
  List<(ValueId, MirOp)> stores,
  int fields,
  int link,
  ValueId made,
  ValueId n,
  ValueId tail,
  Map<ValueId, int> constants,
) {
  final words = List<int?>.filled(fields, 0);
  for (final (id, op) in stores) {
    switch (op) {
      case IntLiteral(:final value):
        constants[id] = value;
      case NullLiteral():
        constants[id] = 0;
      case WriteField(
            :final receiver,
            :final field,
            :final value,
            :final reference,
          )
          when receiver == made:
        if (field == link) {
          if (value != tail || !reference) return null;
        } else if (value == n && !reference) {
          words[field] = null;
        } else if (constants[value] case final word?
            when !reference || word == 0) {
          words[field] = word;
        } else {
          return null;
        }
      default:
        return null;
    }
  }
  return words;
}
