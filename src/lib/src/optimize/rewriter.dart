import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/hir.dart';

import 'cold.dart';
import 'dead.dart';
import 'emitter.dart';
import 'facts.dart';
import 'threading.dart';

/// What replaces calls.
abstract interface class CallPolicy() {
  /// What [call] calls where its receiver is of some of [classes], if those are
  /// known, or of any class.
  HirFunction? targetOf(HirVirtualCall call, Set<HirClass>? classes);

  /// The proven class of every result from [callee], if known.
  HirClass? resultClassOf(HirFunction callee, List<HirValue> arguments);

  /// Whether calls of the runtime's test of types are answered where the
  /// class of the object decides them.
  bool get decidesTypes;

  /// Whether calls of [callee] are replaced by its body, where functions
  /// [around], the last one first, are replaced already. Larger ones are, too, if
  /// the parameters that the body branches on include one of which something
  /// [isKnown].
  bool inlines(
    HirFunction callee,
    List<HirFunction> around,
    bool Function(int parameter) isKnown,
    List<HirValue> arguments, {
    required bool cold,
  });
}

/// Where calls that throw continue, with what is given after the exception and
/// its trace.
typedef Handler = ({HirBlock target, List<HirValue> arguments});

Iterable<HirBlock> _successors(HirBlock block) =>
    block.terminator!.edges.map((edge) => edge.target);

/// Makes the body of [function] anew.
///
/// The old one has only blocks that can be reached.
List<HirBlock> rewrite(
  HirFunction function,
  HirModule module,
  CallPolicy policy,
  HirClass? receiver, [
  Map<HirVirtualCall, Object> literalCalls = const {},
  Map<HirParameter, bool> entryBooleans = const {},
]) {
  threadJumps(function.blocks);
  final emitter = Emitter(module, literalCalls);
  final entry = HirBlock(function.parameters);
  final scope = Scope();
  if (receiver != null) scope.setClasses(entry.parameters.first, {receiver});
  emitter.place = (block: entry, scope: scope, memory: Memory());
  final arguments = entryBooleans.isEmpty
      ? entry.parameters
      : [
          for (final (index, parameter) in function.entry.parameters.indexed)
            if (entryBooleans[parameter] case final value?)
              emitter.add(HirConst(value))
            else
              entry.parameters[index],
        ];
  _BodyCopy(
    function,
    emitter,
    policy,
    around: [function],
    handler: null,
    onReturn: (value) => emitter.end(HirReturn(value)),
  ).copy(arguments);
  return removeDead(entry);
}

/// Adds the body of a function at a place.
final class _BodyCopy(
  final HirFunction _function,
  final Emitter _emitter,
  final CallPolicy _policy, {

  /// The functions whose bodies are around, with this one.
  required final List<HirFunction> around,

  /// Where the call is that this body replaces, if it does.
  final CallPlace? site,
  required final Handler? handler,

  /// Goes on with what the function returns.
  required final void Function(HirValue? value) onReturn,
}) {
  late final _dominators = Dominators(_function.entry, _successors);
  late final _aliases = findAliases(_dominators.order);
  final _values = <HirValue, HirValue>{};

  /// Blocks that edges go past.
  late final _decided = decidedBranches(_dominators);

  /// The blocks that edges go past, by the way out after which their
  /// parameters are used.
  late final _passed = {
    for (final MapEntry(key: block, value: (:using, branch: _))
        in _decided.entries)
      ?using: block,
  };

  /// How many edges enter each block.
  late final _entering = () {
    final result = <HirBlock, int>{};
    for (final block in _dominators.order) {
      if (_decided.containsKey(block)) continue;
      for (final edge in block.terminator!.edges) {
        final next = _past(edge).target;
        result[next] = (result[next] ?? 0) + 1;
      }
    }
    return result;
  }();

  /// [edge], or where it goes on past a block that it decides, which gives
  /// that block's parameters first.
  HirEdge _past(HirEdge edge) {
    final passed = edge.target;
    final decision = _decided[passed];
    if (decision == null) return edge;
    final (:branch, :using) = decision;
    final index = passed.parameters.indexOf(branch.condition as HirParameter);
    final way = (edge.arguments[index] as HirConst).value == true
        ? branch.ifTrue
        : branch.ifFalse;
    HirValue of(HirValue value) {
      final index = value is HirParameter
          ? passed.parameters.indexOf(value)
          : -1;
      return index < 0 ? value : edge.arguments[index];
    }

    return HirEdge(way.target, [
      if (way.target == using) ...edge.arguments,
      ...way.arguments.map(of),
    ]);
  }

  /// The parameters of [block], after those of a block that edges go past to
  /// it.
  List<HirParameter> _parametersOf(HirBlock block) {
    final before = _passed[block];
    return before == null
        ? block.parameters
        : [...before.parameters, ...block.parameters];
  }

  /// The new blocks of those that several edges enter.
  late final _merges = <HirBlock, HirBlock>{};

  /// Where blocks go on that one edge enters.
  late final _places = <HirBlock, Place>{};

  /// What is known at the end of blocks.
  late final _ends = <HirBlock, Scope>{};

  void copy(List<HirValue> arguments) {
    final parameters = _function.entry.parameters;
    for (var i = 0; i < parameters.length; i++) {
      _values[parameters[i]] = arguments[i];
    }
    final blocks = _function.blocks;
    final order = blocks.length == 1 ? blocks : _dominators.order;
    final cold = coldBlocks(order);
    for (final block in order) {
      if (!_enter(block)) continue;
      _isCold = cold.contains(block);
      for (final instruction in block.instructions) {
        final value = _add(instruction);
        if (!_emitter.isReachable) break;
        if (value != null) _values[instruction] = value;
      }
      if (!_emitter.isReachable) continue;
      final end = block.terminator!;
      if (end.edges.isNotEmpty) _ends[block] = _emitter.place!.scope;
      _terminate(end);
    }
  }

  bool _isCold = false;

  /// Goes to where [block] is, if it can be reached.
  bool _enter(HirBlock block) {
    if (block == _function.entry) return true;
    if (_places.remove(block) case final place?) {
      _emitter.place = place;
      return true;
    }
    final merge = _merges[block];
    if (merge == null) {
      _emitter.place = null;
      return false;
    }
    var above = _dominators.parentOf(block);
    while (!_ends.containsKey(above)) {
      above = _dominators.parentOf(above);
    }
    final scope = Scope(_ends[above]);
    _emitter.place = (block: merge, scope: scope, memory: Memory());
    var next = 0;
    for (final parameter in _parametersOf(block)) {
      if (_aliases.containsKey(parameter)) continue;
      _values[parameter] = merge.parameters[next++];
    }
    return true;
  }

  HirValue _of(HirValue value) {
    final found = _values[value];
    if (found != null) return found;
    final alias = _aliases[value];
    return alias == null
        ? throw StateError('${_function.name}: a value is not known.')
        : _of(alias);
  }

  HirValue? _add(HirInstruction instruction) {
    if (instruction is HirVirtualCall) {
      if (_emitter.literalResult(instruction) case final result?) return result;
    }
    final copy = copyInstruction(instruction, _of);
    if (copy is HirCalling) {
      return _call(copy..place = _within(copy.place));
    }
    return _emitter.add(copy);
  }

  /// [place] in this body, where it replaces a call.
  CallPlace? _within(CallPlace? place) =>
      site == null ? place : place?.within(site!) ?? site;

  /// Makes [call] and goes on after it, if code comes there.
  HirValue? _call(HirCalling call, {Handler? handler}) {
    final ending = handler ?? this.handler;
    if (call is HirVirtualCall) {
      final classes = _emitter.classesOf(call.receiver);
      final target = _policy.targetOf(call, classes);
      if (target != null) return _callFor(call, target, ending);
    }
    if (call is HirCall) {
      if (_policy.decidesTypes) {
        if (_emitter.answerOf(call) case final answer?) return answer;
      }
      final target = call.target;
      if (target is HirFunction) {
        return _callFor(call, target, ending);
      }
    }
    return _make(call, ending);
  }

  HirValue? _callFor(HirCalling call, HirFunction target, Handler? ending) {
    final arguments = call.inputs;
    if (_policy.inlines(
      target,
      around,
      (i) => _isKnown(arguments[i]),
      arguments,
      cold: _isCold,
    )) {
      return _inline(target, arguments, ending, call.place);
    }
    final direct = call is HirCall
        ? call
        : (HirCall(target, arguments)..place = call.place);
    final result = _make(direct, ending);
    if (result?.type == HirType.reference) {
      if (_policy.resultClassOf(target, arguments) case final made?) {
        return _emitter.add(HirRefine(result!, {made}));
      }
    }
    return result;
  }

  /// Whether code for [value] may be simpler than for others.
  bool _isKnown(HirValue value) =>
      value is HirConst ||
      value.type == .reference && _emitter.classesOf(value)?.length == 1;

  /// Makes [made], which is not replaced.
  HirValue? _make(HirCalling made, Handler? ending) {
    if (ending == null) return _emitter.add(made);
    final Place(:scope, :memory, block: _) = _emitter.place!;
    final next = HirBlock([?made.type]);
    _emitter.end(
      HirInvoke(made, HirEdge(next), HirEdge(ending.target, ending.arguments)),
    );
    memory.clear();
    _emitter.place = (block: next, scope: Scope(scope), memory: memory);
    return next.parameters.firstOrNull;
  }

  HirValue? _inline(
    HirFunction callee,
    List<HirValue> arguments,
    Handler? handler,
    CallPlace? place,
  ) {
    final scope = _emitter.place!.scope;
    final returns = <(Place, HirValue?)>[];
    _BodyCopy(
      callee,
      _emitter,
      _policy,
      around: [...around, callee],
      site: place,
      handler: handler,
      onReturn: (value) {
        returns.add((_emitter.place!, value));
        _emitter.place = null;
      },
    ).copy(arguments);
    return _merge(returns, callee.result, scope);
  }

  /// Goes on after all of [ways] that have a value of [type], where what is
  /// known in [scope] is.
  HirValue? _merge(List<(Place, HirValue?)> ways, HirType? type, Scope scope) {
    if (ways.isEmpty) {
      _emitter.place = null;
      return null;
    }
    if (ways.length == 1) {
      final (place, value) = ways.single;
      _emitter.place = place;
      return value;
    }
    final after = HirBlock([?type]);
    for (final (place, value) in ways) {
      place.block.end(HirJump(HirEdge(after, [?value])));
    }
    _emitter.place = (block: after, scope: Scope(scope), memory: Memory());
    return after.parameters.firstOrNull;
  }

  /// The new block of [target], which several edges enter.
  HirBlock _mergeOf(HirBlock target) => _merges[target] ??= HirBlock([
    for (final parameter in _parametersOf(target))
      if (!_aliases.containsKey(parameter)) parameter.type,
  ]);

  List<HirValue> _mergeArguments(
    HirBlock target,
    List<HirValue> arguments, [
    int implicit = 0,
  ]) {
    if (arguments.isEmpty) return const [];
    final parameters = _parametersOf(target);
    return [
      for (var i = 0; i < arguments.length; i++)
        if (!_aliases.containsKey(parameters[implicit + i])) arguments[i],
    ];
  }

  bool _hasOneEntry(HirBlock block) => _entering[block] == 1;

  void _bind(HirBlock target, List<HirValue> arguments) {
    if (arguments.isEmpty) return;
    final parameters = _parametersOf(target);
    for (var i = 0; i < arguments.length; i++) {
      _values[parameters[i]] = arguments[i];
    }
  }

  List<HirValue> _arguments(HirEdge edge) => edge.arguments.isEmpty
      ? const []
      : [for (final value in edge.arguments) _of(value)];

  /// Goes on along [edge] from here.
  void _jump(HirEdge edge) {
    final past = _past(edge);
    _goTo(past.target, _arguments(past));
  }

  /// Goes on at [target] from here.
  void _goTo(HirBlock target, List<HirValue> arguments) {
    if (_hasOneEntry(target)) {
      _bind(target, arguments);
      _places[target] = _emitter.place!;
      _emitter.place = null;
      return;
    }
    final merge = _mergeOf(target);
    _emitter.end(HirJump(HirEdge(merge, _mergeArguments(target, arguments))));
  }

  /// The edge to where code goes on for [given], which is one of several of the
  /// block that ends here.
  HirEdge _edge(HirEdge given, {HirValue? condition, bool holds = true}) {
    final edge = _past(given), target = edge.target;
    final arguments = _arguments(edge);
    if (!_hasOneEntry(target)) {
      return HirEdge(_mergeOf(target), _mergeArguments(target, arguments));
    }
    final Place(:scope, :memory, block: _) = _emitter.place!;
    final next = HirBlock();
    _bind(target, arguments);
    final inner = _emitter.scopeAfter(scope, next, condition, holds: holds);
    _places[target] = (block: next, scope: inner, memory: Memory(memory));
    return HirEdge(next);
  }

  void _terminate(HirTerminator end) {
    switch (end) {
      case HirJump(:final edge):
        _jump(edge);
      case HirBranch():
        _branch(end);
      case HirReturn(:final value):
        onReturn(value == null ? null : _of(value));
      case HirThrow(:final exception, :final trace):
        final thrown = [_of(exception), _of(trace)];
        _emitter.end(switch (handler) {
          null => HirThrow(thrown[0], thrown[1]),
          (:final target, :final arguments) => HirJump(
            HirEdge(target, [...thrown, ...arguments]),
          ),
        });
      case HirInvoke(:final call, :final onReturn, :final onThrow):
        if (call is HirVirtualCall) {
          if (_emitter.literalResult(call) case final result?) {
            _goTo(onReturn.target, [result, ...onReturn.arguments.map(_of)]);
            return;
          }
        }
        final caught = _handler(onThrow);
        // A nonreturning call can keep objects alive in its normal successor.
        _isCold |= onReturn.target.terminator is HirUnreachable;
        final copy = copyInstruction(call, _of) as HirCalling;
        final result = _call(
          copy..place = _within(copy.place),
          handler: caught,
        );
        if (!_emitter.isReachable) return;
        _goTo(onReturn.target, [
          if (call.type != null) result!,
          ...onReturn.arguments.map(_of),
        ]);
      case HirExit(:final code):
        _emitter.end(HirExit(_of(code)));
      case HirUnreachable():
        _emitter.end(HirUnreachable());
    }
  }

  void _branch(HirBranch branch) {
    final HirBranch(:condition, :ifTrue, :ifFalse) = branch;
    final value = _of(condition);
    if (value is HirConst) {
      _jump(value.value == true ? ifTrue : ifFalse);
      return;
    }
    _emitter.end(
      HirBranch(
        value,
        _edge(ifTrue, condition: value),
        _edge(ifFalse, condition: value, holds: false),
      ),
    );
  }

  /// Where what [edge] catches goes on.
  Handler _handler(HirEdge edge) {
    final target = edge.target;
    final arguments = _arguments(edge);
    if (!_hasOneEntry(target)) {
      // Exception and trace are supplied by the throw, not by the edge.
      return (
        target: _mergeOf(target),
        arguments: _mergeArguments(target, arguments, 2),
      );
    }
    // Several calls may be made there, so only what dominates all is known.
    final scope = _emitter.place!.scope;
    final next = HirBlock(const [.reference, .reference]);
    _bind(target, [...next.parameters, ...arguments]);
    _places[target] = (block: next, scope: Scope(scope), memory: Memory());
    return (target: next, arguments: const []);
  }
}
