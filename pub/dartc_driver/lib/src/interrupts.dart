part of '../dartc_driver.dart';

/// Whether [body] can end an isolate with another priority than the default,
/// which waits for the next event.
bool _interrupts(MirFunction body) => _hasOp(
  body,
  (op) => switch (op) {
    StaticCall(target: killIsolate, arguments: [_, final priority]) =>
      switch (body.operations[priority]) {
        IntLiteral(value: 1) => false,
        _ => true,
      },
    _ => false,
  },
);

/// Has all code of the program and its packages among [bodies] look whether
/// another isolate ends this one: in each round of a loop, and each time that
/// functions lead back to themselves. Of the libraries, only loops over what an
/// iterator gives do, since a program's own can go on for ever. Without all these
/// code comes to an end. The [heapless] functions go on until they return. If
/// these are only some bodies, as [each] one tells, all of the program look.
void _pollInterrupts(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> heapless, {
  bool each = false,
}) {
  final entered = each ? null : _repeated(bodies);
  final short = each ? null : _Short(bodies);
  bodies.updateAll((id, body) {
    if (TableOp.of(body) != null || heapless.contains(id)) return body;
    final isOfProgram = _isOfProgram(id);
    final polled = {
      for (final MapEntry(key: header, value: blocks)
          in body.dominators.loops.entries)
        if (isOfProgram
            ? short == null || !short.ends(body, header, blocks)
            : _iterates(id, body, blocks))
          header,
      if (entered?.contains(id) ?? isOfProgram) body.blocks.first.id,
    };
    if (polled.isEmpty) return body;
    var value = body.valueLimit, last = body.blockLimit;
    final blocks = <BasicBlock<MirOp>>[];
    for (final block in body.blocks) {
      if (!polled.contains(block.id)) {
        blocks.add(block);
        continue;
      }
      final rest = BlockId(last++), end = BlockId(last++);
      final own = ValueId(value++), at = ValueId(value++);
      final place = ValueId(value++), word = ValueId(value++);
      final one = ValueId(value++), ends = ValueId(value++);
      blocks
        ..add(
          block.changed(
            definitions: [
              (own, FunctionReference(currentIsolate)),
              (at, IntLiteral(isolateInterruption)),
              (place, IntAdd(own, at)),
              (word, ReadShared(place)),
              (one, IntLiteral(1)),
              (ends, WordEquals(word, one)),
            ],
            end: Branch(ends, Edge(end), Edge(rest)),
          ),
        )
        ..add(block.changed(id: rest, parameters: const []))
        ..add(
          BasicBlock(
            end,
            const [],
            [(ValueId(value++), StaticCall(endInterrupted, const []))],
            // It goes on while a command is read, which can take the hash codes
            // of objects of the program.
            Jump(Edge(rest)),
            cold: true,
          ),
        );
    }
    return body.withBlocks(blocks);
  });
}

/// Whether the [loop] of a library asks an iterator for more. A short one is part
/// of the loop already, so what is for all iterables counts too.
bool _iterates(Declaration id, MirFunction body, Set<BlockId> loop) =>
    _iterating.hasMatch(id.library) &&
    (_ofIterables.hasMatch(id.name) ||
        loop.any(
          (id) => body.blockTable[id]!.definitions.any(
            (d) => d.$2.callees.any((c) => _next.hasMatch(c.name)),
          ),
        ));

final _iterating = RegExp(r'^(dart:(core|collection)|dartc:_iterables)');
final _next = RegExp('moveNext|advance');
final _ofIterables = RegExp(r'^Iterable\.|moveNext|advance');

bool _isOfProgram(Declaration id) =>
    id.library.startsWith('file:') ||
    id.library.startsWith('package:') &&
        !id.library.startsWith('package:dartc_libraries/');

/// Functions of the program so that no other one of it leads back to itself
/// without a call of one of these. Few are enough, and each costs time.
Set<Declaration> _repeated(Map<Declaration, MirFunction> bodies) {
  // Stands for a call of what a value names, which can be each named function.
  const any = Declaration(library: 'dartc:isolates', name: 'any');
  final calls = <Declaration, Set<Declaration>>{any: {}};
  for (final MapEntry(key: id, value: body) in bodies.entries) {
    final called = calls[id] = {};
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        final isNamed = op is FunctionReference || op is TableOp;
        (isNamed ? calls[any]! : called).addAll(
          op.callees.where(bodies.containsKey),
        );
        if (op is Invoke) called.add(any);
      }
    }
  }
  final found = <Declaration>{};
  while (true) {
    final count = found.length;
    final left = calls.keys.where((id) => !found.contains(id)).toList();
    for (final group in _calleeFirst(
      left,
      (id) => calls[id]!.where((c) => !found.contains(c)),
    )) {
      // Each way back leads to one that comes no later in the group.
      final places = {for (final (i, id) in group.indexed) id: i};
      final back = <Declaration>{}, given = <Declaration>{};
      for (final id in group) {
        for (final callee in calls[id]!) {
          final place = places[callee];
          if (place == null || !_isOfProgram(callee)) continue;
          if (place <= places[id]!) back.add(callee);
          if (!_isOfProgram(id)) given.add(callee);
        }
      }
      found.addAll(back.isEmpty ? given : back);
    }
    if (found.length == count) return found;
  }
}

/// Tells which loops end soon, so that one around them can look instead.
final class _Short(final Map<Declaration, MirFunction> _bodies) {
  /// The functions without a loop, also in those that they call.
  late final _functions = calleeOrder(_bodies.keys, (id) {
    if (_isOfList(id, _elements) || _isOfList(id, _length)) return const [];
    // What else a list has can make it longer.
    if (_isOfList(id, _any)) return [id];
    final body = _bodies[id]!;
    return body.dominators.loops.isNotEmpty ||
            _hasOp(body, (op) => op is Invoke)
        ? [id]
        : body.callees.where(_bodies.containsKey);
  });

  /// Whether the loop at [header] counts from a number that is not negative up to
  /// a small one or the length of a list or text, which are in memory, and does
  /// little in each round.
  bool ends(MirFunction body, BlockId header, Set<BlockId> blocks) {
    final loops = body.dominators.loops, first = body.blockTable[header]!;
    if (loops.keys.any((h) => h != header && blocks.contains(h))) return false;
    if (first.end case Branch(:final condition, :final yes, :final no)
        when blocks.contains(yes.block) && !blocks.contains(no.block)) {
      if (body.operations[condition] case IntLess(:final left, :final right)) {
        final counter = first.parameters.indexOf(left);
        final limit = body.operations[right], of = limit?.inputs ?? const [];
        // What a caller gives can be any number, and a list or text that is
        // another in each round can be longer each time.
        return counter >= 0 &&
            header != body.blocks.first.id &&
            _isShort(limit) &&
            body.blocks.every((block) {
              final isInside = blocks.contains(block.id);
              return block.end.edges.every((e) {
                    if (e.block != header) return true;
                    final next = body.operations[e.arguments[counter]];
                    return isInside
                        ? _isMore(body, next, left)
                        : _isLiteral(next, from: 0);
                  }) &&
                  (!isInside ||
                      !block.parameters.any(of.contains) &&
                          block.definitions.every(
                            (d) => !of.contains(d.$1) && _isPlain(d.$2),
                          ));
            });
      }
    }
    return false;
  }

  bool _isShort(MirOp? limit) => switch (limit) {
    IntLiteral(:final value) => value <= 1 << 12,
    StringLength() => true,
    StaticCall(:final target) => _isOfList(target, _length),
    _ => false,
  };

  /// Whether [id] is the [member] of lists that are all of the libraries. That
  /// an index can be wrong has long code, which leaves the loop.
  bool _isOfList(Declaration id, RegExp member) =>
      !_isOfProgram(id) &&
      member.hasMatch(id.name) &&
      !_named(id).followedBy(_named(id).expand(_named)).any(_isOfProgram);

  /// What [id] names. If it is one of several, a table has these.
  List<Declaration> _named(Declaration id) => _bodies[id]?.callees ?? const [];

  static const _lists = r'^(\*?List|_\w*List|_Elements|_CodeUnits)\b.*';
  static final _any = RegExp(_lists);
  static final _length = RegExp(_lists + r'\bget(:|ter )length\b');
  static final _elements = RegExp(_lists + r'[ .]\[\]=?(\[|<|$)');

  bool _isPlain(MirOp op) =>
      op is! Invoke &&
      op.callees.every(
        (c) => !_bodies.containsKey(c) || _functions.contains(c),
      );

  static bool _isMore(MirFunction body, MirOp? next, ValueId counter) =>
      next is IntAdd &&
      next.left == counter &&
      _isLiteral(body.operations[next.right], from: 1);

  static bool _isLiteral(MirOp? op, {required int from}) =>
      op is IntLiteral && op.value >= from;
}
