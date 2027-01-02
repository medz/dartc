part of '../dartc_lowering.dart';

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
          case FunctionOp(:final named) when named.contains(callee):
          case WriteString(:final target) when target == callee:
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

/// A number for each value of every function in a program.
final class _Values(final Map<Declaration, MirFunction> bodies) {
  final _first = <Declaration, int>{};
  late final int count;

  this {
    var next = 0;
    for (final MapEntry(:key, :value) in bodies.entries) {
      _first[key] = next;
      next += value.valueLimit;
    }
    count = next;
  }

  int operator [](Declaration owner) => _first[owner]!;

  int of(Declaration owner, ValueId id) => _first[owner]! + id.index;

  /// What each parameter of a block or function gets, from edges and calls in
  /// the program. Both escape analysis and length inference follow arguments
  /// back this way. [visit] gets every other operation of each block, with the
  /// number of the first value of its function.
  List<List<int>?> sources(void Function(int, BlockId, ValueId, MirOp) visit) {
    final sources = List<List<int>?>.filled(count, null);
    for (final body in bodies.values) {
      final from = _first[body.declaration]!;
      void connect(int target, List<ValueId> ps, List<ValueId> vs) {
        for (var i = 0; i < vs.length; i++) {
          (sources[target + ps[i].index] ??= []).add(from + vs[i].index);
        }
      }

      final blocks = body.blockTable;
      for (final b in body.blocks) {
        for (final (id, op) in b.definitions) {
          if (op case StaticCall(:final target, :final arguments)) {
            if (bodies[target] case final callee?) {
              connect(_first[target]!, callee.parameters, arguments);
              continue;
            }
          }
          visit(from, b.id, id, op);
        }
        for (final e in b.end.edges) {
          connect(from, blocks[e.block]!.parameters, e.arguments);
        }
      }
    }
    return sources;
  }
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
    return LoweringPlan._(
      frameBytes == 0 || closed.collecting.isEmpty
          ? null
          : _frameDestinations(this, frameBytes),
      {
        for (final body in bodies)
          for (final block in body.blocks)
            for (final (_, op) in block.definitions)
              if (op case NewChain(:final length))
                (body.declaration, length): ?_length(
                  _values.of(body.declaration, length),
                ),
      },
    );
  }

  Iterable<MirFunction> get bodies => _functions.values;
  MirFunction? operator [](Declaration id) => _functions[id];

  late final _values = _Values(_functions);
  late final _incoming = _index();
  final _literals = <int, int>{};

  List<List<int>?> _index() {
    final unknown = roots.toSet();
    final incoming = _values.sources((from, _, id, op) {
      if (op case FunctionOp(:final named)) unknown.addAll(named);
      if (op is IntLiteral) _literals[from + id.index] = op.value;
    });
    for (final f in unknown) {
      for (final p in this[f]?.parameters ?? const <ValueId>[]) {
        incoming[_values.of(f, p)] = null;
      }
    }
    return incoming;
  }

  /// What is known of the lengths that reach this value. Visit each source list
  /// at most once.
  _Lengths? _length(int value) {
    final sources = _incoming;
    final pending = [value], seen = <int>{};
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
    return maximum == null ? null : _Lengths(maximum, fixed: fixed);
  }
}

/// The largest of some nonnegative lengths, and whether all agree.
final class _Lengths(final int maximum, {required final bool fixed});

final class LoweringPlan._(
  final Map<Declaration, int>? _destinations,
  final Map<(Declaration, ValueId), _Lengths> _lengths,
) {
  /// All storage for this closed command dies with its owning calls.
  bool get frameOnly => _destinations != null;

  /// The LIR of a private constructor may receive a destination.
  Map<Declaration, int>? arities(Map<Declaration, int>? source) {
    if (source == null) return null;
    final extra = _destinations?.keys;
    if (extra == null || extra.isEmpty) return source;
    return {...source, for (final id in extra) id: source[id]! + 1};
  }
}

/// No mutable inputs except declared references. Cell storage, including
/// the scalar worker table, must be local to the activation using it.
bool _privateCalls(CallInputs inputs) {
  final collecting = inputs.closed.collecting;
  final services = {consoleLine, decimalLine, runRanges};
  for (final f in inputs.bodies) {
    if (f.signature.returnsLanes) return false;
    final tracked = collecting.contains(f.declaration);
    final cells = <ValueId>{};
    for (final b in f.blocks) {
      for (final (id, op) in b.definitions) {
        switch (op) {
          // Boxing can allocate on a path inside a single MIR operation.
          // These sites have no caller-provided frame destination.
          case ToGeneral(boxTag: _?) ||
              JoinStrings() ||
              WriteString() ||
              CloneInstance():
          case NewInstance(storage: .heap) when !tracked:
          case StaticCall(:final target)
              when !tracked && collecting.contains(target):
            return false;
          case NewCells():
            cells.add(id);
          case ReadCell(:final area) || WriteCell(:final area)
              when !cells.contains(area):
          case Invoke() ||
              ForeignCall(record: _?) ||
              KeepAlive() ||
              NewChain() ||
              ByteListOp() ||
              ArrayOp() ||
              SpanOp() ||
              ReadBinding() ||
              WriteBinding():
          case FunctionOp(:final named) when named.any(collecting.contains):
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
  final borrowed = <Declaration, int>{};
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
