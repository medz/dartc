part of '../dartc_frontend.dart';

typedef _Decision = void Function(_Block yes, _Block no);

/// An abrupt path already has an exceptional exit. Only the normal paths
/// supply values to their common continuation.
T? _normal<T>(T Function() emit) {
  try {
    return emit();
  } on _Abrupt {
    return null;
  }
}

final class _Block(final BlockId id, final List<ValueId> parameters) {
  final definitions = <(ValueId, MirOp)>[];
  bool cold = false;
  late Transfer end;
}

/// Where a captured variable lives: consecutive words of a frame area or of
/// a heap environment, one for each lane.
typedef _Cell = ({_Kind kind, ValueId area, int slot, bool heap});

/// Builds the MIR of one body. Every expression gives a typed value. What
/// is known of an operand is read from that value and never from the source
/// a second time.
final class _Builder(
  final ExecutableElement element,
  final LibraryMir sources,
) {
  _Objects get objects => sources._objects;

  /// Only a command has general words, text and a way to report an error. A
  /// C library that needs one of them is refused.
  bool get executable => sources.entry != null;

  final _cells = <Element, _Cell>{};
  _Callback? _callback;
  late final _handles = <Element, _Callback>{};
  ValueId? _enclosingContext, _context, _exceptionOut;
  int _inherited = 0;
  final _handlers = <_ExceptionKind, _Handler>{};

  /// The innermost node being built, where a refusal stops.
  AstNode? at;

  /// Whether the body depends on which classes the program creates.
  bool open = false;

  /// The classes that an object of any type can have. More of them can turn
  /// up while other bodies are built, and then this one is built again.
  Iterable<_Class> get _possible {
    open = true;
    return objects.possible;
  }

  Declaration request(ExecutableElement target, List<_Kind> types) {
    final id = sources._request(target, types);
    if (at case final at?) sources.uses.putIfAbsent(id, () => at);
    return id;
  }

  bool get _void =>
      element is ConstructorElement ||
      element.returnType is VoidType ||
      sources._discardsResult(element);
  _Breakable? _breakable;
  _TestedReceiver? _tested;

  /// The variables of this activation that no closure captures.
  final _locals = <Element, _Typed>{};
  Map<ValueId, Expression>? _nativeResults;
  // A scope retains bindings, not their initial values. The receiver has
  // no variable element and never changes.
  List<VariableElement?>? _retained;
  late final _Typed _this;
  var _types = const <_Kind>[];
  final _blocks = <_Block>[];
  late _Block _current;
  var _nextValue = 0;
  bool guarded = false;

  /// The number of try statements around the statement being built.
  var _tries = 0;

  _Block _block([int parameters = 0]) {
    final block = _Block(BlockId(_blocks.length), [
      for (var i = 0; i < parameters; i++) ValueId(_nextValue++),
    ]);
    _blocks.add(block);
    return block;
  }

  ValueId _define(MirOp operation) {
    final id = ValueId(_nextValue++);
    _current.definitions.add((id, operation));
    return id;
  }

  MirFunction build(
    FunctionBody body,
    Declaration declaration,
    List<_Kind> types,
  ) {
    _parameters(types);
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        if (element == sources.entry) {
          _expression(expression);
          _finishVoid();
        } else {
          _return(expression);
        }
      case BlockFunctionBody(:final block):
        if (!_statement(block)) {
          at = body;
          if (_void) {
            _finishVoid();
          } else if (executable &&
              element.library.typeSystem.isNullable(element.returnType)) {
            _exit(_as(_null, sources._resultOf(element)));
          } else {
            throw const _OutsideSlice();
          }
        }
      default:
        at = body;
        throw const _OutsideSlice();
    }
    return _finish(declaration);
  }

  void _parameters(List<_Kind> types) {
    _types = types;
    _current = _block(types.fold(0, (n, t) => n + t.lanes.length));
    final values = _typed(types, _current.parameters);
    final offset =
        _hasReceiver(element) ||
            element is LocalFunctionElement && _callback == null
        ? 1
        : 0;
    if (_callback case final action?) {
      if (!action.listener) _define(StaticCall(checkCallbackThread, []));
      _handles[action.variable] = action;
    }
    if (_hasReceiver(element)) {
      _this = values.first;
      if (_this.kind case _Instances(:final classes)
          when classes.any((c) => objects.finalizable(c.element))) {
        (_retained ??= []).add(null);
      }
    }
    if (types.lastOrNull case final _CatchMode mode) {
      _inherited = mode.bits;
      _exceptionOut = values.last.word;
    }
    _contexts(values);
    for (final (i, p) in element.formalParameters.indexed) {
      _initialize(p, values[i + offset]);
    }
  }

  /// The values of [kinds] whose lanes are, one after the other, [words].
  List<_Typed> _typed(Iterable<_Kind> kinds, List<ValueId> words) {
    var at = 0;
    return [
      for (final kind in kinds)
        _Typed(kind, words.sublist(at, at += kind.lanes.length)),
    ];
  }

  MirFunction _finish(Declaration declaration, {CallSignature? signature}) =>
      MirFunction(
        declaration,
        [
          for (final block in _blocks)
            BasicBlock(
              block.id,
              block.parameters,
              block.definitions,
              block.end,
              cold: block.cold,
            ),
        ],
        signature:
            signature ?? _callSignature(_types, sources._resultOf(element)),
      );

  /// A cast may observe the object that an expression gives, even through a
  /// void result.
  void _return(Expression expression) {
    final kind = sources._resultOf(element);
    if (_void) {
      final value = _expression(expression);
      return kind == _Value.managed ? _exit(_toGeneral(value)) : _finishVoid();
    }
    _exit(_as(_evaluated(expression, element.returnType), kind));
  }

  void _finishVoid() => _exit(_null);

  void _exit(_Typed result) {
    _lastUses();
    _current.end = Return(
      result.lanes.length == 1
          ? result.word
          : _define(ConstructRecord(result.lanes)),
    );
  }

  /// Ends a path that control cannot reach.
  Never _unreachable() {
    _exit(_zero(sources._resultOf(element)));
    throw const _Abrupt();
  }

  /// Ends the path with the service call [last], which does not return.
  void _stop(ValueId last) {
    final result = sources._resultOf(element);
    _exit(result.lanes.length == 1 ? .of(result, last) : _zero(result));
  }

  void _lastUses([int from = 0]) {
    final bindings = _retained;
    if (bindings == null) return;
    for (var i = from; i < bindings.length; i++) {
      final variable = bindings[i];
      _define(
        KeepAlive(
          variable == null
              ? _this.word
              : _cells[variable]?.area ?? _locals[variable]!.word,
        ),
      );
    }
  }

  /// What [build] gives for [node], which a refusal inside it names.
  T _building<T>(AstNode node, T Function() build) {
    final outer = at;
    at = node;
    try {
      final result = build();
      at = outer;
      return result;
    } on _Abrupt {
      at = outer;
      rethrow;
    }
  }

  WordEquals _not(MirOp condition) => _isZero(_define(condition));

  WordEquals _isZero(ValueId condition) => WordEquals(condition, _literal(0));

  /// The value of the arm that [test] selects.
  _Typed _choose(
    ValueId test,
    _Typed Function() whenTrue,
    _Typed Function() whenFalse, [
    List<Element> variables = const [],
  ]) => _arms(_decision(test), whenTrue, whenFalse, variables);

  /// Runs one of two paths. Their results meet in a kind that holds both,
  /// which each path converts to once the other is known.
  _Typed _arms(
    _Decision test,
    _Typed Function() whenTrue,
    _Typed Function() whenFalse, [
    List<Element> variables = const [],
  ]) {
    final yes = _block(), no = _block();
    test(yes, no);
    final before = _values(variables);
    _current = yes;
    final a = _normal(whenTrue), yesExit = _current;
    final after = _values(variables);
    _enter(no, variables, before);
    final b = _normal(whenFalse);
    return _joinValues(variables, [
      if (a != null) (yesExit, a, after),
      if (b != null) (_current, b, _values(variables)),
    ]);
  }

  /// The value of the path that was taken. Each converts its own to a kind
  /// that holds all of them, once they are known.
  _Typed _joinValues(
    List<Element> variables,
    List<(_Block, _Typed, List<ValueId>)> paths,
  ) {
    if (paths.isEmpty) throw const _Abrupt();
    final kind = paths
        .map((path) => path.$2.kind)
        .reduce((a, b) => _joinKinds(a, b) ?? (throw const _OutsideSlice()));
    (_Block, List<ValueId>) leave((_Block, _Typed, List<ValueId>) path) {
      final (exit, value, bindings) = path;
      _current = exit;
      final lanes = _as(value, kind).lanes;
      return (_current, [...bindings, ...lanes]);
    }

    final values = _joinPaths(variables, paths.map(leave).toList());
    return _Typed(kind, values.sublist(values.length - kind.lanes.length));
  }
}
