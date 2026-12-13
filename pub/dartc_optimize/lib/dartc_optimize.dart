import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';

part 'src/accumulators.dart';
part 'src/cells.dart';
part 'src/constructions.dart';
part 'src/boolean_returns.dart';
part 'src/leaf_calls.dart';
part 'src/parallel.dart';
part 'src/scalars.dart';

extension MirOptimization on MirFunction {
  /// Substitutes effect-free constant results known for this closed program.
  /// Argument definitions stay in order. A known test visits only its live arm.
  MirFunction foldCalls(Map<Declaration, MirOp> results) {
    if (results.isEmpty || !callees.any(results.containsKey)) return this;
    final constants = <ValueId, MirOp>{};
    final folded = <BasicBlock<MirOp>>[];
    for (final b in blocks) {
      final defs = <(ValueId, MirOp)>[];
      for (final (v, op) in b.definitions) {
        final replacement = switch (op) {
          StaticCall(:final target) => results[target] ?? op,
          IsNull(:final value) when constants[value] is NullLiteral =>
            IntLiteral(1),
          _ => op,
        };
        if (replacement is NullLiteral || replacement is IntLiteral) {
          constants[v] = replacement;
        }
        defs.add((v, replacement));
      }
      var end = b.end;
      if (end case Branch(:final condition, :final yes, :final no)) {
        if (constants[condition] case IntLiteral(:final value)) {
          end = Jump(value == 0 ? no : yes);
        }
      }
      folded.add(BasicBlock(b.id, b.parameters, defs, end));
    }
    return withBlocks(_reachable(folded));
  }

  /// Folds local projections, turns sums of returned self calls and objects
  /// made around them into loops, and bypasses empty arms of conditionals.
  MirFunction optimize() {
    final projected = constructInLoops(
      accumulateSums(_foldBooleanReturns(_foldLocalValues(this))),
    );
    final forwards = {
      for (final block in projected.blocks)
        if (block.parameters.isEmpty && block.definitions.isEmpty)
          if (block.end case Jump(:final edge)) block.id: edge,
    };
    // A loop leaves a block that only returned the recursive arms' results
    // without predecessors.
    if (forwards.isEmpty) return withBlocks(_reachable(projected.blocks));
    Edge forward(Edge edge) => forwards[edge.block] ?? edge;
    final forwarded = <BlockId, BasicBlock<MirOp>>{};
    for (final block in projected.blocks) {
      final end = switch (block.end) {
        Branch(:final condition, :final yes, :final no) => Branch(
          condition,
          forward(yes),
          forward(no),
        ),
        Jump(:final edge) => Jump(forward(edge)),
        final Return end => end,
      };
      forwarded[block.id] = BasicBlock(
        block.id,
        block.parameters,
        block.definitions,
        end,
      );
    }
    return withBlocks(_reachable(forwarded.values));
  }
}

MirFunction _foldLocalValues(MirFunction body) {
  final cells = <ValueId, BlockId>{};
  final records = <ValueId, List<ValueId>>{};
  final aliases = <ValueId, ValueId>{};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case NewCells():
          cells[id] = block.id;
        case ConstructRecord(:final fields):
          records[id] = fields;
        case ProjectRecord(:final record, :final index):
          if (records[record] case final fields?) {
            final field = fields[index];
            aliases[id] = aliases[field] ?? field;
          }
        default:
          break;
      }
    }
  }
  if (records.isEmpty) return cells.isEmpty ? body : _promoteCells(body, cells);
  final retained = {
    ...body.borrowedArguments,
    if (body.signature.recordResult != 0)
      for (final block in body.blocks)
        if (block.end case Return(:final value)) value,
  };
  ValueId use(ValueId id) => aliases[id] ?? id;
  final projected = body.withBlocks([
    for (final block in body.blocks)
      BasicBlock(block.id, block.parameters, [
        for (final (id, op) in block.definitions)
          if ((op is! ConstructRecord || retained.contains(id)) &&
              !aliases.containsKey(id))
            (id, mapMirInputs(op, use)),
      ], mapTransfer(block.end, use, (id) => id)),
  ]);
  return cells.isEmpty ? projected : _promoteCells(projected, cells);
}

Iterable<BasicBlock<MirOp>> _reachable(Iterable<BasicBlock<MirOp>> blocks) {
  final byId = {for (final b in blocks) b.id: b};
  final live = <BlockId>{}, pending = [blocks.first.id];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (live.add(id)) pending.addAll(byId[id]!.end.edges.map((e) => e.block));
  }
  return blocks.where((b) => live.contains(b.id));
}
