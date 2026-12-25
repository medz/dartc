part of '../dartc_frontend.dart';

/// A test that leads to one of two blocks. Nothing needs the block for the
/// other [answer] if that is known.
final class const _Decision(
  final void Function(_Block yes, _Block no) call, [
  final bool? answer,
]) {
  _Decision get not => _Decision((yes, no) => call(no, yes), switch (answer) {
    final known? => !known,
    null => null,
  });
}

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

/// Builds the MIR of one body. Every expression gives a typed value. What
/// is known of an operand is read from that value and never from the source
/// a second time.
final class _Builder(
  /// The function whose source is being read. It changes while a superclass
  /// initializes its part of an object.
  var _Routine routine,
  final LibraryMir sources,
  final _Unit _unit,
) {
  /// The instance that whatever this body asks for comes from.
  Declaration? get origin => switch (_unit) {
    _Instance(:final id) => id,
    _ => null,
  };

  /// The words for the types that the callers pass, by their places.
  final _hidden = <int, ValueId>{};

  /// How many of the parameters come after these words.
  var _last = 0;

  /// How to name the type arguments of the object that is looked at.
  final _viewed = <TypeParameterElement, ValueId Function()>{};

  /// What types and private names mean in the source being read.
  late _Scope scope = routine;
  ExecutableElement get element => routine.element;

  /// What the code read now belongs to: [element], or the variable that an
  /// initializer is for.
  late Element declaring = element;
  LibraryElement get library => scope.library;

  _Objects get objects => sources._objects;

  /// Where a throw goes, or null if it leaves this body.
  _Handler? _handler;

  /// The innermost finally block that a jump out of here has to run.
  _Finally? _finally;

  /// What keeps the current element while the body of a `sync*` runs.
  _Typed? _iterator;

  /// The future that the body of an `async` function settles.
  _Typed? _future;

  /// The subscription that the body of an `async*` function runs for.
  _Typed? _generator;

  bool _prints = false;

  /// The object that the enclosing catch clause has caught.
  _Caught? _caught;

  /// The innermost node being built, where a refusal stops.
  AstNode? at;

  /// What the function under construction gives.
  late _Kind _result;

  /// The kind that holds every value of [type] here.
  _Kind? _declared(DartType? type) =>
      type == null ? null : sources._declared(scope.resolve(type));

  /// The objects whose memory the arguments of the current call name.
  final _lenders = <ValueId>[];

  Declaration request(_Routine target, List<_Kind> types) {
    final id = sources._request(target, types, origin);
    if (at case final at?) sources.uses.putIfAbsent(id, () => at);
    return id;
  }

  /// Whether this is the function that the process enters.
  bool get _isEntry => origin != null && origin == sources.start;

  bool get _void =>
      routine.isBody ||
      _iterator != null ||
      _future != null ||
      _generator != null ||
      element.returnType is VoidType ||
      _isEntry;
  _Breakable? _breakable;
  _TestedReceiver? _tested;

  /// The variables in scope. A shared one is in a [_Box].
  final _locals = <Element, _Typed>{};
  // A scope retains bindings, not their initial values. The receiver has
  // no variable element and never changes.
  List<VariableElement?>? _retained;
  _Typed? _this;
  var _types = const <_Kind>[];
  final _blocks = <_Block>[];
  late _Block _current;
  var _nextValue = 0;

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
    _body(body);
    return _finish(declaration);
  }

  void _body(FunctionBody body) {
    final operation = _machineOperation(element);
    if (operation != null) {
      final result = _primitive(operation, [
        for (final p in element.formalParameters) _readVariable(p),
      ]);
      return _exit(_as(result, _result));
    }
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        _return(expression);
      case BlockFunctionBody(:final block):
        if (!_statement(block)) {
          at = body;
          if (_void) {
            _finishVoid();
          } else if (library.typeSystem.isNullable(routine.returnType)) {
            _exit(_as(_null, _result));
          } else {
            throw const _OutsideSlice();
          }
        }
      case EmptyFunctionBody() when _isPrimitive(element):
        final result = _primitive(element.name!, [
          for (final p in element.formalParameters) _readVariable(p),
        ]);
        _void ? _finishVoid() : _exit(_as(result, _result));
      case EmptyFunctionBody() when _isNative(element):
        at = body;
        final result = _callExternal(element, [
          for (final p in element.formalParameters) _readVariable(p),
        ]);
        _void ? _finishVoid() : _exit(_as(result, _result));
      case EmptyFunctionBody():
        at = body;
        _exit(_as(_withoutBody(), _result));
      default:
        at = body;
        throw const _OutsideSlice();
    }
  }

  /// What a function without a body does: it redirects, or its receiver has
  /// no code for it, or nothing connected it to its code.
  /// [External functions](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2817-L2821)
  _Typed _withoutBody() {
    final e = element;
    if (e is ConstructorElement && e.redirectedConstructor != null) {
      final args = [for (final p in e.formalParameters) _readVariable(p)];
      return _instantiate(routine, args);
    }
    if (e.isAbstract) {
      return _forward(null, routine, _this!, [
        for (final p in e.formalParameters)
          (name: p.isNamed ? p.name : null, value: _readVariable(p)),
      ]);
    }
    _connect(e);
    throw const _OutsideSlice();
  }

  /// Starts a function that takes values of [types].
  List<_Typed> _begin(List<_Kind> types, [_Kind? result]) {
    _types = types;
    _result =
        result ??
        (_isEntry
            ? _Value.integer
            : sources._lending.contains(origin)
            ? _Value.address
            : sources._resultOf(routine.canonical));
    _current = _block(types.fold(0, (n, t) => n + t.lanes.length));
    final values = _typed(types, _current.parameters);
    return values;
  }

  void _receive(_Typed value) {
    _this = value;
    if (value.kind case final _Instances kind
        when sources
            ._boundsOf(kind)
            .any((t) => objects.finalizable(t.element))) {
      (_retained ??= []).add(null);
    }
  }

  /// Starts a function whose code can name what is around it, such as the type
  /// variables of its receiver or those of the functions around a local one.
  List<_Typed> _beginWithin(List<_Kind> types, [_Kind? result]) {
    final values = _begin(types, result);
    closures.plan(element);
    if (routine.hasReceiver) _receive(values.first);
    if (element is LocalFunctionElement) _captures(values.first);
    return values;
  }

  List<_Typed> _parameters(List<_Kind> types, [_Kind? result]) {
    final values = _beginWithin(types, result), offset = routine.offset;
    for (final (i, p) in element.formalParameters.indexed) {
      final value = values[i + offset];
      if (value.kind == _Value.address) {
        _initialize(p, _fromC(value.word, routine.typeOf(p)));
      } else if (value.kind != _Value.arguments) {
        _initialize(p, value);
      } else if (_names(sources._bodyOf(element)!).contains(p)) {
        _initialize(p, _commandArguments(value));
      }
    }
    return values;
  }

  /// The values of [kinds] whose lanes are, one after the other, [words].
  List<_Typed> _typed(Iterable<_Kind> kinds, List<ValueId> words) {
    var at = 0;
    return [
      for (final kind in kinds)
        _Typed(kind, words.sublist(at, at += kind.lanes.length)),
    ];
  }

  MirFunction _finish(Declaration declaration, {List<Lane>? results}) {
    final parameters = _blocks.first.parameters;
    final hidden = [
      for (final place in _unit.demand.places)
        _hidden[place] ?? ValueId(_nextValue++),
    ];
    final lanes = [for (final type in _types) ...type.lanes]
      ..insertAll(parameters.length - _last, hidden.map((_) => .pointer));
    parameters.insertAll(parameters.length - _last, hidden);
    sources.signatures?[declaration] = parameters.length;
    if (hidden.isNotEmpty) sources.scalarFunctions?.remove(declaration);
    final blocks = [
      for (final block in _blocks)
        BasicBlock(
          block.id,
          block.parameters,
          block.definitions,
          block.end,
          cold: block.cold,
        ),
    ];
    // Deferred functions can keep this for what it knows of types and names.
    _blocks.clear();
    return MirFunction(
      declaration,
      coolDominated(blocks),
      signature: sources._signatureOf(lanes, results ?? _result.lanes),
    );
  }

  /// A cast may observe the object that an expression gives, even through a
  /// void result.
  void _return(Expression expression) {
    final kind = _result;
    if (_future != null) return _exit(_as(_settling(expression), kind));
    if (_void) {
      final value = _expression(expression);
      return kind == _Value.managed && !_isHidden(value.kind)
          ? _exit(_toGeneral(value))
          : _finishVoid();
    }
    _exit(_as(_evaluated(expression, element.returnType), kind));
  }

  void _finishVoid() => _exit(_zero(_result));

  /// Returns [result], after each finally block around the return.
  void _exit(_Typed result) {
    if (_finally case final scope?) {
      return _leaveTry(scope, #returns, (value) => _exit(value!), result);
    }
    _end(result);
  }

  void _end(_Typed result) {
    if (_isEntry) result = _runEvents();
    _lastUses();
    if (_future case final future?) {
      _callOwn('_returned', [_futureType], [future, result]);
      _current.end = Return(_null.word);
      return;
    }
    _current.end = Return(
      result.lanes.length == 1
          ? result.word
          : _define(ConstructRecord(result.lanes)),
    );
  }

  /// Ends a path that control cannot reach.
  Never _unreachable() {
    _stop(_null.word);
    throw const _Abrupt();
  }

  /// Ends the path with the service call [last], which does not return.
  void _stop(ValueId last) {
    if (_future != null || _result.lanes.length == 1) {
      _current.end = Return(last);
    } else {
      _end(_zero(_result));
    }
  }

  void _lastUses([int from = 0]) {
    final bindings = _retained;
    if (bindings == null) return;
    for (var i = from; i < bindings.length; i++) {
      final variable = bindings[i];
      _define(
        KeepAlive(variable == null ? _this!.word : _locals[variable]!.word),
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
    if (test.answer case final known?) return known ? whenTrue() : whenFalse();
    final yes = _block(), no = _block();
    test.call(yes, no);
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
