part of '../dartc_optimize.dart';

/// Makes a choice before a loop that every trip would make alike. The blocks
/// that make it move, so the program has them once as before. A field that
/// only some answers read can follow when the loop no longer asks.
MirFunction _chooseAhead(MirFunction body) {
  var ahead = body;
  for (var next = _choiceAhead(body); next != null; next = _choiceAhead(next)) {
    ahead = next;
  }
  return identical(ahead, body) ? body : _shareReads(ahead);
}

/// [f] with one choice less in a loop, or null if each depends on the trip.
/// A call leaves few registers to what was chosen.
MirFunction? _choiceAhead(MirFunction f) {
  if (f.blocks.length < 5) return null;
  final loops = _Entered(f);
  for (final header in loops.headers) {
    if (loops.graph.blocks[header]!.cold || loops.calls(header)) continue;
    for (final id in loops.dominators.inOrder(header)) {
      if (id == header || loops.graph.blocks[id]!.parameters.isEmpty) continue;
      final choice = _FixedChoice(loops, header, loops.graph.blocks[id]!);
      if (choice.isFixed) return choice.moved();
    }
  }
  return null;
}

/// The ways through the loop at [_header] that end in [_join], from the last
/// block that all of them pass.
final class _FixedChoice(
  final _Entered _loops,
  final BlockId _header,
  final BasicBlock<MirOp> _join,
) {
  late final _loop = _loops.loop(_header);
  late final _first = _loops.graph.blocks[_loops.dominators.parent(_join.id)]!;

  /// The blocks between [_first] and [_join].
  final _between = <BlockId>{};

  /// What the choice reads of other blocks in the loop, computed before it.
  final _copies = <ValueId, ValueId>{};
  final _ahead = <(ValueId, MirOp)>[];

  late final bool isFixed =
      _first.end is Branch &&
      !_first.cold &&
      _follows(_first) &&
      _loops.graph.incoming[_join.id]!.every(
        (b) => b.id == _first.id || _between.contains(b.id),
      );

  /// Whether all that [block] leads to before [_join] only chooses, by what
  /// no trip changes.
  bool _follows(BasicBlock<MirOp> block) =>
      (block.end is Branch || block.end is Jump) &&
      block.end.inputs.every(_isFixed) &&
      block.end.edges.every((e) => e.arguments.every(_isFixed)) &&
      block.end.edges.every((e) => e.block == _join.id || _enters(e.block));

  bool _enters(BlockId id) {
    if (id == _header || !_loop.contains(id)) return false;
    if (!_between.add(id)) return true;
    final block = _loops.graph.blocks[id]!;
    return !block.cold &&
        block.definitions.every(
          (d) => _onlyChooses(d.$2) && d.$2.inputs.every(_isFixed),
        ) &&
        _follows(block);
  }

  bool _isFixed(ValueId v) {
    final home = _loops.homes[v];
    if (!_loop.contains(home) || _between.contains(home)) return true;
    final op = _loops.graph.ops[v];
    return op != null && _onlyChooses(op) && op.inputs.every(_isFixed);
  }

  static bool _onlyChooses(MirOp op) =>
      _onlyTests(op) || op is IntAnd || op is IntOr;

  ValueId _use(ValueId v) {
    final home = _loops.homes[v];
    if (!_loop.contains(home) || _between.contains(home)) return v;
    return _copies[v] ??= _loops.define(
      _ahead,
      _loops.graph.ops[v]!.withInputs(_use),
    );
  }

  MirFunction moved() {
    final f = _loops.body, way = _loops.entering(_header)!.id;
    final entry = BlockId(f.blockLimit), chosen = BlockId(f.blockLimit + 1);
    BlockId place(BlockId id) => id == _join.id ? chosen : id;
    final between = [
      for (final b in f.blocks)
        if (_between.contains(b.id))
          b.changed(
            definitions: [
              for (final (v, op) in b.definitions) (v, op.withInputs(_use)),
            ],
            end: mapTransfer(b.end, _use, place),
          ),
    ];
    final end = mapTransfer(_first.end, _use, place);
    final enter = _loops.graph.blocks[way]!.end.edges.firstWhere(
      (e) => e.block == _header,
    );
    return _joinPaths(
      f.withBlocks([
        for (final b in f.blocks)
          if (!_between.contains(b.id)) ...[
            if (b.id == _header) ...[
              BasicBlock(entry, const [], _ahead, end),
              ...between,
              BasicBlock(chosen, _join.parameters, const [], Jump(enter)),
            ],
            if (b.id == way)
              b.changed(
                end: b.end.mapEdges(
                  (e) => e.block == _header ? Edge(entry) : e,
                ),
              )
            else if (b.id == _first.id)
              b.changed(end: Jump(Edge(_join.id)))
            else if (b.id == _join.id)
              b.changed(parameters: const [])
            else
              b,
          ],
      ]),
    );
  }
}
