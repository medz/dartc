part of '../dartc_lowering.dart';

enum ListUse() {
  unused,
  length,
  other,
}

/// The largest UTF-8 view that can reach this parameter from the closed MIR
/// graph. An unknown producer or an address-taken callee keeps the general ABI.
int? maxUtf8Argument(
  Iterable<MirFunction> bodies,
  Declaration callee,
  int parameter,
) {
  int? maximum;
  for (final body in bodies) {
    if (!body.callees.contains(callee)) continue;
    final sizes = <ValueId, int>{};
    for (final block in body.blocks) {
      for (final (id, op) in block.definitions) {
        switch (op) {
          case IntegerText():
            sizes[id] = op.maximum;
          case IntToString():
            sizes[id] = maxDecimalBytes;
          case StringLiteral(:final text):
            sizes[id] = utf8.encode(text).length;
          case FunctionReference(:final target) || WriteString(:final target)
              when target == callee:
            return null;
          case StaticCall(:final target, :final arguments)
              when target == callee:
            final bytes = sizes[arguments[parameter]];
            if (bytes == null) return null;
            if (maximum == null || bytes > maximum) maximum = bytes;
          default:
            break;
        }
      }
    }
  }
  return maximum;
}

/// Command arguments admit only observation and forwarding. A closed graph
/// that observes a string also carries the vector alongside the count.
ListUse listUse(MirFunction body, Map<Declaration, Set<int>> signatures) {
  final indices = signatures[body.declaration];
  if (indices == null) return .unused;
  final lists = {for (final i in indices) body.parameters[i]};
  var uses = ListUse.unused;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      final allowed = switch (op) {
        ListLength(:final list) => lists.contains(list),
        ArgumentAt(:final list, :final index) =>
          lists.contains(list) && !lists.contains(index),
        StaticCall(:final target, :final arguments) => arguments.indexed.every(
          (arg) =>
              lists.contains(arg.$2) ==
              (signatures[target]?.contains(arg.$1) ?? false),
        ),
        _ => !op.inputs.any(lists.contains),
      };
      if (!allowed) return .other;
      if (op is ListLength ||
          op is ArgumentAt ||
          op is StaticCall && op.arguments.any(lists.contains)) {
        uses = .length;
      }
    }
    if (block.end case Return(:final value) when lists.contains(value)) {
      return .other;
    }
    if (block.end case Branch(:final condition)
        when lists.contains(condition)) {
      return .other;
    }
    if (block.end.edges.any((e) => e.arguments.any(lists.contains))) {
      return .other;
    }
  }
  return uses;
}

typedef _Input = (Declaration, ValueId);

// Both escape analysis and length inference follow arguments back
// through parameters. Index resolved calls here and let the analysis
// handle calls outside the program along with other local definitions.
Map<_Input, List<_Input>> _argumentSources(
  Map<Declaration, MirFunction> bodies,
  void Function(Declaration, ValueId, MirOp) visitLocal,
) {
  final incoming = <_Input, List<_Input>>{};
  for (final body in bodies.values) {
    final from = body.declaration;
    void connect(Declaration target, List<ValueId> ps, List<ValueId> vs) {
      for (final (i, v) in vs.indexed) {
        (incoming[(target, ps[i])] ??= []).add((from, v));
      }
    }

    final blocks = body.indexBlocks();
    for (final b in body.blocks) {
      for (final (id, op) in b.definitions) {
        if (op case StaticCall(:final target, :final arguments)) {
          final f = bodies[target];
          if (f != null) {
            connect(target, f.parameters, arguments);
            continue;
          }
        }
        visitLocal(from, id, op);
      }
      for (final e in b.end.edges) {
        connect(from, blocks[e.block]!.parameters, e.arguments);
      }
    }
  }
  return incoming;
}

/// Trace an input through the incoming edges of block and function
/// parameters. Stop at literals and refuse unknown callers or producers.
final class CallInputs(
  final Map<Declaration, MirFunction> _functions,
  final Iterable<Declaration> roots, {
  final HeapCalls closed = noHeapCalls,
  final int frameBytes = 0,
}) {
  /// Keep only the facts lowering needs after the call graph is released.
  LoweringPlan finish() {
    final destinations = frameBytes == 0 || closed.collecting.isEmpty
        ? null
        : _frameDestinations(this, frameBytes);
    return LoweringPlan._(
      destinations,
      destinations != null || closed.collecting.isEmpty
          ? null
          : _ConstructionGrants(this, closed),
      {
        for (final body in bodies)
          for (final block in body.blocks)
            for (final (_, op) in block.definitions)
              if (op case NewChain(:final length))
                (body.declaration, length): ?_length(body.declaration, length),
      },
    );
  }

  Iterable<MirFunction> get bodies => _functions.values;
  MirFunction? operator [](Declaration id) => _functions[id];

  late final _incoming = _index();
  final _literals = <_Input, int>{};

  Map<_Input, List<_Input>> _index() {
    final unknown = roots.toSet();
    final incoming = _argumentSources(_functions, (from, id, op) {
      if (op is FunctionReference) unknown.add(op.target);
      if (op is IntLiteral) _literals[(from, id)] = op.value;
    });
    for (final f in unknown) {
      for (final p in this[f]?.parameters ?? const <ValueId>[]) {
        incoming.remove((f, p));
      }
    }
    return incoming;
  }

  /// The largest of the nonnegative lengths reaching this value, and
  /// whether all agree. Visit each source list at most once.
  ({int maximum, bool fixed})? _length(Declaration owner, ValueId id) {
    final sources = _incoming;
    final pending = [(owner, id)], seen = <_Input>{};
    int? maximum;
    var fixed = true;
    while (pending.isNotEmpty) {
      final key = pending.removeLast();
      if (!seen.add(key)) continue;
      if (sources[key] case final next?) {
        pending.addAll(next);
      } else if (_literals[key] case final value? when value >= 0) {
        if (maximum != null && maximum != value) fixed = false;
        if (maximum == null || value > maximum) maximum = value;
      } else {
        return null;
      }
    }
    return maximum == null ? null : (maximum: maximum, fixed: fixed);
  }
}

final class LoweringPlan._(
  final Map<Declaration, int>? _destinations,
  final _ConstructionGrants? _grants,
  final Map<_Input, ({int maximum, bool fixed})> _lengths,
) {
  /// All storage for this closed command dies with its owning calls.
  bool get frameOnly => _destinations != null;

  /// The LIR of a private constructor may receive a destination.
  Map<Declaration, int>? arities(Map<Declaration, int>? source) {
    if (source == null) return null;
    final extra = _destinations?.keys ?? _grants?.builders.keys;
    if (extra == null || extra.isEmpty) return source;
    return {...source, for (final id in extra) id: source[id]! + 1};
  }
}

/// No mutable inputs except declared references. Cell storage, including
/// the scalar worker table, must be local to the activation using it.
bool _privateCalls(CallInputs inputs) {
  final collecting = inputs.closed.collecting;
  const services = {
    consoleLine,
    decimalLine,
    readProperty,
    updateProperty,
    detachEvents,
    runRanges,
  };
  for (final f in inputs.bodies) {
    if (f.signature.returnsLanes) return false;
    final tracked = collecting.contains(f.declaration);
    final cells = <ValueId>{};
    for (final b in f.blocks) {
      for (final (id, op) in b.definitions) {
        switch (op) {
          // Boxing can allocate on a path inside a single MIR operation.
          // These sites have no caller-provided frame destination.
          case ToGeneral(boxTag: _?) || JoinStrings() || WriteString():
          case NewInstance(storage: .heap) when !tracked:
          case StaticCall(:final target)
              when (!tracked && collecting.contains(target)) ||
                  (target == updateProperty && !collecting.contains(target)):
            return false;
          case NewCells():
            cells.add(id);
          case ReadCell(:final area) || WriteCell(:final area)
              when !cells.contains(area):
          case Invoke() ||
              KeepAlive() ||
              NewChain() ||
              ByteListOp() ||
              ArrayOp() ||
              SpanOp() ||
              ReadBinding() ||
              WriteBinding():
          case FunctionReference(:final target)
              when collecting.contains(target):
          case StaticCall(:final target)
              when inputs[target] == null && !services.contains(target):
            return false;
          default:
            break;
        }
      }
    }
  }

  return true;
}

/// Each site needs its own space. A call with reference inputs or output
/// borrows from its caller. Otherwise no object can leave its activation.
/// Charge each owner's space once, even for mutually exclusive paths.
Map<Declaration, int>? _frameDestinations(CallInputs inputs, int available) {
  final collecting = inputs.closed.collecting;
  if (!_privateCalls(inputs)) return null;
  final local = collecting.where(inputs._functions.containsKey).toSet();
  final order = calleeOrder(
    local,
    (id) => inputs[id]!.callees.where(local.contains),
  );
  if (order.length != local.length) return null;
  final borrowed = {
    if (collecting.contains(updateProperty))
      updateProperty: heapFormat.allocationSize(3),
  };
  for (final id in order) {
    final f = inputs[id]!;
    var bytes = 0;
    final seen = <BlockId>{};
    var loop = false;
    for (final b in f.blocks) {
      seen.add(b.id);
      loop |= b.end.edges.any((e) => seen.contains(e.block));
      for (final (_, op) in b.definitions) {
        bytes += switch (op) {
          NewInstance(storage: .heap, :final fields) =>
            heapFormat.allocationSize(fields),
          StaticCall(:final target) => borrowed[target] ?? 0,
          _ => 0,
        };
        if (bytes > available) return null;
      }
    }
    if (bytes == 0) continue;
    if (loop) return null;
    if (f.signature.references.isEmpty &&
        !f.signature.returnsReference &&
        !f.signature.returnsLanes) {
      available -= bytes;
    } else {
      // The common register ABI has six word arguments.
      if (inputs.roots.contains(id) || f.parameters.length >= 6) return null;
      borrowed[id] = bytes;
    }
  }
  return borrowed;
}
