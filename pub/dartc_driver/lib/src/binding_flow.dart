part of '../dartc_driver.dart';

/// Bindings are never undone on a normal edge. First find what a call binds
/// on every return, then intersect incoming facts at every selected body.
Map<Declaration, MirFunction> _bindReads(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
  Map<Declaration, LazyVariable> lazy,
) {
  if (lazy.isEmpty) return bodies;
  final observed = <Declaration>{};
  final calls = <Declaration, List<Declaration>>{};
  for (final body in bodies.values) {
    final targets = calls[body.declaration] = <Declaration>[];
    for (final target in body.callees) {
      if (lazy[target]?.single != null) {
        observed.add(target);
      } else if (bodies.containsKey(target)) {
        targets.add(target);
      }
    }
  }
  if (observed.isEmpty) return bodies;
  final flow = _BindingFlow(bodies, observed)..findReturns(calls);
  final entries = <Declaration, _Bound>{};
  final pending = _Pending(const []);
  void enter(Declaration id, _Bound bound) {
    if (!bodies.containsKey(id)) return;
    final prior = entries[id];
    if (prior == null) entries[id] = _Bound.of(bound);
    if (prior == null || prior.meet(bound)) pending.add(id);
  }

  for (final root in roots) {
    enter(root, flow.nothing);
  }
  while (pending.isNotEmpty) {
    final id = pending.next();
    void look(MirOp op, _Bound bound) {
      if (op case FunctionOp(:final named)) {
        for (final target in named) {
          enter(target, flow.nothing);
        }
      }
      if (op is StaticCall && !flow.binds(op, bound)) {
        // A throw also leads to the report of an object that nothing catches.
        for (final target in op.callees) {
          enter(target, bound);
        }
      }
    }

    final body = bodies[id]!, entry = entries[id]!;
    if (flow.changes(body)) {
      flow.follow(body, entry, (_, op, bound) {
        look(op, bound);
        return false;
      });
    } else if (body.onlyCalls) {
      for (final target in body.callees) {
        enter(target, entry);
      }
    } else {
      for (final (_, op) in flow.steps(body).expand((s) => s)) {
        look(op, entry);
      }
    }
  }
  return {
    for (final body in bodies.values)
      if (entries[body.declaration] case final bound?)
        body.declaration: flow.read(body, bound, lazy),
  };
}

/// Bodies to look at again, first come first served, each at most once.
final class _Pending(Iterable<Declaration> first) {
  final _queue = Queue.of(first), _waiting = first.toSet();

  bool get isNotEmpty => _queue.isNotEmpty;

  void add(Declaration id) {
    if (_waiting.add(id)) _queue.add(id);
  }

  Declaration next() {
    final id = _queue.removeFirst();
    _waiting.remove(id);
    return id;
  }
}

Map<Declaration, Set<Declaration>> _callers(
  Map<Declaration, List<Declaration>> calls,
) {
  final users = <Declaration, Set<Declaration>>{};
  for (final MapEntry(key: caller, value: targets) in calls.entries) {
    for (final target in targets) {
      (users[target] ??= {}).add(caller);
    }
  }
  return users;
}

/// The bodies that can lead back to themselves.
Set<Declaration> _recursive(Map<Declaration, MirFunction> bodies) => {
  for (final group in _calleeFirst(
    bodies.keys,
    (id) => bodies[id]!.callees.where(bodies.containsKey),
  ))
    if (group.length > 1 ||
        bodies[group.single]!.callees.contains(group.single))
      ...group,
};

/// Finds mutually recursive groups in one walk. Only calls within a group can
/// change a summary after its first pass.
///
/// What is on the way from a root and has no group yet is open. A call back to
/// one of these joins all that were opened after it, so `starts` keeps only
/// where the groups can still begin.
List<Set<Declaration>> _calleeFirst(
  Iterable<Declaration> ids,
  Iterable<Declaration> Function(Declaration) calls,
) {
  const closed = 1 << 62;
  final groups = <Set<Declaration>>[], places = <Declaration, int>{};
  final open = <Declaration>[], starts = <int>[];
  final path = <(int, Iterator<Declaration>)>[];
  void enter(Declaration id) {
    final place = places[id] = open.length;
    open.add(id);
    starts.add(place);
    path.add((place, calls(id).iterator));
  }

  for (final root in ids) {
    if (!places.containsKey(root)) enter(root);
    while (path.isNotEmpty) {
      final (place, next) = path.last;
      if (next.moveNext()) {
        final target = next.current;
        if (places[target] case final earlier?) {
          while (starts.last > earlier) {
            starts.removeLast();
          }
        } else {
          enter(target);
        }
        continue;
      }
      path.removeLast();
      if (starts.last != place) continue;
      starts.removeLast();
      final group = open.sublist(place).toSet();
      open.length = place;
      for (final id in group) {
        places[id] = closed;
      }
      groups.add(group);
    }
  }
  return groups;
}

/// A loop header can receive a different value after the first iteration.
/// Only propagate equal arguments at joins with all predecessors visited.
MirFunction _pruneIntegerBranches(MirFunction body) {
  if (body.blocks.length == 1) return body;
  final headers = {
    for (final block in body.blocks)
      for (final edge in block.end.edges)
        if (edge.block.index <= block.id.index) edge.block,
  };
  final values = <ValueId, int>{};
  final inputs = {
    body.blocks.first.id: List<int?>.filled(body.parameters.length, null),
  };
  final blocks = <BasicBlock<MirOp>>[];
  int? valueOf(ValueId id) => values[id];
  var changed = false;
  for (final block in body.blocks) {
    final arguments = inputs[block.id];
    if (arguments == null) continue;
    if (!headers.contains(block.id)) {
      for (final (i, parameter) in block.parameters.indexed) {
        if (arguments[i] case final value?) values[parameter] = value;
      }
    }
    for (final (id, op) in block.definitions) {
      if (_integerValue(op, valueOf) case final value?) {
        values[id] = value;
      }
    }
    var end = block.end;
    if (end case Branch(:final condition, :final yes, :final no)) {
      if (values[condition] case final value?) {
        end = Jump(value == 0 ? no : yes);
        changed = true;
      }
    }
    for (final edge in end.edges) {
      final prior = inputs[edge.block];
      if (prior == null) {
        inputs[edge.block] = [for (final arg in edge.arguments) values[arg]];
      } else {
        for (final (i, arg) in edge.arguments.indexed) {
          if (prior[i] != values[arg]) prior[i] = null;
        }
      }
    }
    blocks.add(identical(end, block.end) ? block : block.changed(end: end));
  }
  return changed ? body.withBlocks(pruneScalars(blocks)) : body;
}

int? _integerValue(MirOp op, int? Function(ValueId) read) => switch (op) {
  IntLiteral(:final value) => value,
  IntAdd(:final left, :final right) ||
  IntSubtract(:final left, :final right) ||
  IntMultiply(:final left, :final right) ||
  IntAnd(:final left, :final right) ||
  WordEquals(:final left, :final right) ||
  IntLess(:final left, :final right) => switch ((read(left), read(right))) {
    (final int a, final int b) => switch (op) {
      IntAdd() => a + b,
      IntSubtract() => a - b,
      IntMultiply() => a * b,
      IntAnd() => a & b,
      WordEquals() => a == b ? 1 : 0,
      _ => a < b ? 1 : 0,
    },
    _ => null,
  },
  _ => null,
};

/// Some of the getters that the flow observes, by their numbers.
extension type _Bound._(Uint32List _words) implements Object {
  new(int count) : this._(Uint32List((count + 31) >> 5));
  new of(_Bound other) : this._(.fromList(other._words));

  bool contains(int i) => _words[i >> 5] >> (i & 31) & 1 != 0;
  void add(int i) => _words[i >> 5] |= 1 << (i & 31);

  void addAll(_Bound other) {
    for (var i = 0; i < _words.length; i++) {
      _words[i] |= other._words[i];
    }
  }

  /// Keeps those that [other] has too, and tells whether any was not.
  bool meet(_Bound other) {
    var changed = false;
    for (var i = 0; i < _words.length; i++) {
      final common = _words[i] & other._words[i];
      changed |= common != _words[i];
      _words[i] = common;
    }
    return changed;
  }
}

/// Binding is monotone. A back edge to a dominating header can only add
/// facts to those true on entry, so the first iteration determines the meet.
/// A write matters here only when some body can invoke that getter.
final class _BindingFlow(
  final Map<Declaration, MirFunction> _bodies,
  Iterable<Declaration> observed,
) {
  final Map<Declaration, int> _numbers = {
    for (final (i, getter) in observed.indexed) getter: i,
  };
  late final nothing = _Bound(_numbers.length);

  /// What each body binds on every return, if anything.
  final _returns = <Declaration, _Bound>{};

  final _steps = <Declaration, List<List<(ValueId, MirOp)>>>{};

  /// The operations of each block of [body] that bind something or name a
  /// function.
  List<List<(ValueId, MirOp)>> steps(MirFunction body) =>
      _steps[body.declaration] ??= [
        for (final b in body.blocks)
          b.names || b.has(.binding)
              ? [...b.definitions.where(_matters)]
              : const [],
      ];

  bool _matters((ValueId, MirOp) definition) => switch (definition.$2) {
    WriteBinding(:final word) => _numbers.containsKey(word.getter),
    final op => op.trait?.names ?? false,
  };

  void findReturns(Map<Declaration, List<Declaration>> calls) {
    late final users = _callers(calls);
    for (final component in _calleeFirst(calls.keys, (id) => calls[id]!)) {
      final pending = _Pending(component);
      while (pending.isNotEmpty) {
        final id = pending.next(), body = _bodies[id]!;
        if (!changes(body)) continue;
        final (:returns, reached: _) = follow(
          body,
          nothing,
          (_, _, _) => false,
        );
        if (returns == null ||
            !_Bound.of(returns).meet(_returns[id] ?? nothing)) {
          continue;
        }
        _returns[id] = returns;
        (users[id] ?? const {}).where(component.contains).forEach(pending.add);
      }
    }
  }

  /// Whether something in [body] can bind a getter.
  bool changes(MirFunction body) =>
      body.has(.binding) ||
      body.callees.any(
        (id) => _numbers.containsKey(id) || _returns.containsKey(id),
      );

  /// Whether [call] runs a getter that is [bound].
  bool binds(StaticCall call, _Bound bound) => switch (_numbers[call.target]) {
    final i? => bound.contains(i),
    null => false,
  };

  /// Goes through [body], which starts with what [entry] has. [reads] sees
  /// what is bound before each step and tells whether a read of a word can take
  /// its place. The result has what is bound on every return and at the start
  /// of each block that a path reaches.
  ({_Bound? returns, BlockTable<_Bound> reached}) follow(
    MirFunction body,
    _Bound entry,
    bool Function(ValueId, MirOp, _Bound) reads,
  ) {
    final reached = BlockTable<_Bound>(body.blockLimit);
    reached[body.blocks.first.id] = _Bound.of(entry);
    _Bound? returns;
    final steps = this.steps(body);
    for (final (i, block) in body.blocks.indexed) {
      final at = reached[block.id];
      if (at == null) continue;
      var thrown = at, end = block.end;
      for (final (id, op) in steps[i]) {
        // A call that throws can stop before it binds anything.
        final caught = block.catches(id);
        if (caught) thrown = _Bound.of(at);
        // A read of a word throws nothing, so it leaves its handler.
        if (reads(id, op, at) && caught) end = Jump((end as Catch).next);
        _bind(op, at);
      }
      if (end is Return) {
        returns == null ? returns = at : returns.meet(at);
      }
      for (final edge in end.edges) {
        if (edge.block.index <= block.id.index) continue;
        final arriving = end is Catch && edge == end.handler ? thrown : at;
        if (reached[edge.block] case final prior?) {
          prior.meet(arriving);
        } else {
          reached[edge.block] = _Bound.of(arriving);
        }
      }
    }
    return (returns: returns, reached: reached);
  }

  void _bind(MirOp op, _Bound at) {
    switch (op) {
      case StaticCall(:final target):
        if (_numbers[target] case final i?) {
          at.add(i);
        } else if (_returns[target] case final bound?) {
          at.addAll(bound);
        }
      case WriteBinding(:final word):
        at.add(_numbers[word.getter]!);
      default:
        break;
    }
  }

  /// [body] with reads of the words in place of the calls that find them bound.
  MirFunction read(
    MirFunction body,
    _Bound entry,
    Map<Declaration, LazyVariable> lazy,
  ) {
    if (!body.callees.any(_numbers.containsKey)) return body;
    final found = <ValueId>{};
    final (returns: _, :reached) = follow(body, entry, (id, op, bound) {
      final reads = op is StaticCall && binds(op, bound);
      if (reads) found.add(id);
      return reads;
    });
    MirOp replaced(ValueId id, MirOp op) => found.contains(id)
        ? ReadBinding(lazy[(op as StaticCall).target]!.single!)
        : op;
    return body.withBlocks([
      for (final b in body.blocks)
        if (reached[b.id] != null)
          if (found.isEmpty)
            b
          else
            b
                .replacing(replaced)
                .changed(
                  end: switch (b.end) {
                    Catch(:final call, :final next) when found.contains(call) =>
                      Jump(next),
                    final end => end,
                  },
                ),
    ]);
  }
}
