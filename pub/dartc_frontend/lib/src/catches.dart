part of '../dartc_frontend.dart';

/// What a failed check throws: a constant object of the library class [type]
/// with this [message], and the text of that object.
enum _Failure(final String type, final String text, [final String? message]) {
  missingMethod('_MissingMember', 'NoSuchMethodError'),
  typeError('_TypeError', 'TypeError'),
  lateInitialization('_LateError', 'LateInitializationError'),
  zeroDivisor(
    'IntegerDivisionByZeroException',
    'IntegerDivisionByZeroException',
  ),
  assertion('AssertionError', 'Assertion failed'),
  noElement('StateError', 'Bad state: No element', 'No element'),
  noMatch('StateError', 'Bad state: No pattern matches', 'No pattern matches'),
  closed('StateError', 'Bad state: Library is closed', 'Library is closed'),
  format(
    'FormatException',
    'FormatException: Not an integer',
    'Not an integer',
  ),
  range('RangeError', 'RangeError: Index out of range', 'Index out of range'),
  unresolved(
    'ArgumentError',
    'Invalid argument(s): Library or symbol not found',
    'Library or symbol not found',
  ),
  unsupported(
    'UnsupportedError',
    'Unsupported operation: Cannot change this list',
    'Cannot change this list',
  ),
}

final class _Failures(final LibraryMir sources) {
  /// The text and the constant of each object, by the function that makes it.
  final made = <Declaration, ({String text, String symbol})>{};

  static Declaration declaration(_Failure failure) =>
      (library: 'dartc:failures', name: failure.name);

  _Class of(_Failure failure, LibraryElement library) {
    final core = library.typeProvider.objectType.element.library;
    return sources._objects.at(core.getClass(failure.type)!.thisType);
  }

  ConstantReference object(_Failure failure, LibraryElement library) {
    final cls = of(failure, library);
    sources._objects.created.add(cls);
    sources._generalInstances = sources._generalInstances.union(cls.kind);
    final symbol = sources._constants.add(cls.tag, [
      for (final MapEntry(key: field, value: (:kind, slot: _, size: _, type: _))
          in cls.fields.entries)
        if (failure.message case final text? when field.name == 'message')
          _address(sources._string(text).symbol)
        else
          for (final _ in kind.lanes) _bits(0),
    ]);
    made[declaration(failure)] = (text: failure.text, symbol: symbol);
    return ConstantReference(symbol);
  }
}

/// A path that throws. Its last values are the object, which may be that of a
/// known failure, and the trace.
typedef _Thrown = (_Block, List<ValueId>, _Failure?);

/// Where a throw inside a try statement goes on. It supplies the values of
/// the [variables] that the statement writes and drops what was bound after
/// [retained].
final class _Handler(final List<Element> variables, final int retained) {
  final throws = <_Thrown>[];
}

/// The general words of a thrown object and its trace.
typedef _Caught = ({ValueId object, ValueId trace});

/// How a finally block keeps what it throws again.
final class const _CaughtKind() implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer, .pointer];

  @override
  String get key => 'caught';
}

/// Ends the current expression when control has left it.
final class const _Abrupt() implements Exception;

/// The ways out of a try statement whose finally block has yet to run. A
/// jump to a statement around it has at most this [depth].
final class _Finally(final _Handler handler, final int depth) {
  final exits = <Object, _Exit>{};
}

/// One way to leave: the paths that take it, each with a value of [kind],
/// and how it goes on after the finally block.
final class _Exit(final _Kind? kind, final void Function(_Typed?) resume) {
  final _Paths paths = [];
}

/// [Try](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19198-L19375)
extension on _Builder {
  int get _bindings => _retained?.length ?? 0;

  /// Calls a body of the program. What it throws goes to the innermost
  /// handler here, or else to the caller.
  ValueId _called(StaticCall call) {
    final result = _define(call), handler = _handler;
    if (handler == null) return result;
    final next = _block(), landing = _block()..cold = true;
    _current.end = Catch(result, Edge(next.id), Edge(landing.id));
    _current = landing;
    final object = _define(CaughtObject());
    _throw((object: object, trace: _keptTrace()));
    _current = next;
    return result;
  }

  /// Ends the path by throwing [caught]. Only the object of a [failure] is
  /// reported without asking for its text.
  void _throw(_Caught caught, [_Failure? failure]) {
    if (failure == null && executable) {
      _deferred(uncaughtObject, const [_Value.managed], _Value.nullValue, (
        f,
        _,
      ) {
        f._uncaughtBody();
        return null;
      });
    }
    if (_handler case final handler?) {
      _lastUses(handler.retained);
      // A failing assignment has not installed its result, so the last
      // successful one is what the handler sees.
      handler.throws.add((
        _current,
        [..._values(handler.variables), caught.object, caught.trace],
        failure,
      ));
      return;
    }
    const signature = CallSignature(references: {0});
    _keepTrace(caught.trace);
    _stop(
      _define(StaticCall(throwObject, [caught.object], signature: signature)),
    );
  }

  /// Ends the path by throwing the general word [object] here.
  void _throwNew(ValueId object, [_Failure? failure]) =>
      _throw((object: object, trace: _traceOf(object)), failure);

  /// [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11747-L11790)
  Never _sourceThrow(Expression e) {
    final value = _expression(e);
    if (_isNull(value) case final absent?) {
      _require(_define(_isZero(absent)), .typeError);
    }
    _throwNew(_toGeneral(value).word);
    throw const _Abrupt();
  }

  Never _rethrow() {
    _throw(_caught!);
    throw const _Abrupt();
  }

  void _require(ValueId condition, _Failure failure, {bool cold = false}) {
    final pass = _block(), fail = _block();
    fail.cold = cold;
    _current.end = Branch(condition, Edge(pass.id), Edge(fail.id));
    _current = fail;
    _throwNew(_failed(failure), failure);
    _current = pass;
  }

  Never _fail(_Failure failure) {
    _throwNew(_failed(failure), failure);
    throw const _Abrupt();
  }

  /// Runs [body] with a handler for what it throws. Gives whether every path
  /// through it left.
  (_Handler, bool) _guarded(List<Element> variables, bool Function() body) {
    final outer = _handler;
    final handler = _handler = _Handler(variables, _bindings);
    final returns = body();
    _handler = outer;
    return (handler, returns);
  }

  /// Continues with what reached [handler].
  _Caught _handle(_Handler handler) => _thrown(
    _joinPaths(handler.variables, [
      for (final (block, values, _) in handler.throws) (block, values),
    ]),
  );

  _Caught _thrown(List<ValueId> values) =>
      (object: values[values.length - 2], trace: values.last);

  bool _try(TryStatement node) {
    final last = node.finallyBlock;
    if (last == null) return _tryCatch(node);
    final variables = _modified(node);
    final outer = _finally;
    late final _Finally scope;
    final (handler, returns) = _guarded(variables, () {
      _finally = scope = _Finally(_handler!, _breakable?.depth ?? 0);
      final returns = node.catchClauses.isEmpty
          ? _statement(node.body)
          : _tryCatch(node);
      _finally = outer;
      return returns;
    });
    if (!returns) _leaveTry(scope, #normal, (_) {});
    if (handler.throws.isNotEmpty) {
      final (:object, :trace) = _handle(handler);
      _leaveTry(
        scope,
        #throws,
        (value) => _throw(_thrown(value!.lanes)),
        _Typed(const _CaughtKind(), [object, trace]),
      );
    }
    return _afterwards(scope, last);
  }

  /// Leaves the statement of [scope] once its finally block has run.
  void _leaveTry(
    _Finally scope,
    Object key,
    void Function(_Typed?) resume, [
    _Typed? value,
  ]) {
    _lastUses(scope.handler.retained);
    scope.exits.putIfAbsent(key, () => _Exit(value?.kind, resume)).paths.add((
      _current,
      [..._values(scope.handler.variables), ...?value?.lanes],
    ));
  }

  /// All ways out share one copy of the finally [block]. A word says which
  /// one goes on after it, unless the block itself leaves.
  bool _afterwards(_Finally scope, Block block) {
    final normal = scope.exits.remove(#normal);
    final exits = [...scope.exits.values, ?normal];
    final variables = scope.handler.variables;
    final paths = <(_Block, List<ValueId>)>[];
    final kept = _values(variables).length;
    for (final (index, exit) in exits.indexed) {
      for (final (from, values) in exit.paths) {
        _current = from;
        paths.add((
          from,
          [
            ...values.take(kept),
            if (exits.length > 1) _literal(index),
            for (final (i, other) in exits.indexed)
              if (other.kind case final kind?)
                ...i == index ? values.skip(kept) : _zero(kind).lanes,
          ],
        ));
      }
    }
    if (paths.isEmpty) return true;
    final words = _joinPaths(variables, paths).skip(kept).toList();
    if (_statement(block)) return true;
    final after = _values(variables);
    final payloads = _typed([
      for (final exit in exits) ?exit.kind,
    ], words.sublist(exits.length > 1 ? 1 : 0)).iterator;
    for (final (index, exit) in exits.indexed) {
      final value = exit.kind == null || !payloads.moveNext()
          ? null
          : payloads.current;
      if (index == exits.length - 1) {
        exit.resume(value);
        continue;
      }
      final test = _define(WordEquals(words.first, _literal(index)));
      final yes = _block(), no = _block();
      _current.end = Branch(test, Edge(yes.id), Edge(no.id));
      _enter(yes, variables, after);
      exit.resume(value);
      _current = no;
    }
    return normal == null;
  }

  /// The first clause that accepts the object runs. If none does, the
  /// object is thrown again.
  bool _tryCatch(TryStatement node) {
    final variables = _modified(node);
    final (handler, returns) = _guarded(variables, () => _statement(node.body));
    final _Paths normal = [if (!returns) (_current, _values(variables))];
    var pending = handler.throws;
    for (final clause in node.catchClauses) {
      final (accepted, others) = _match(clause, variables, pending);
      pending = others;
      if (accepted.isEmpty) continue;
      final caught = _thrown(_joinPaths(variables, accepted));
      if (!_clause(clause, caught)) {
        normal.add((_current, _values(variables)));
      }
    }
    for (final (block, values, failure) in pending) {
      _enter(block, variables, values);
      _throw(_thrown(values), failure);
    }
    if (normal.isEmpty) return true;
    _joinPaths(variables, normal);
    return false;
  }

  /// The paths among [thrown] that [clause] accepts, and the others. Only an
  /// object that is not known needs a test.
  (_Paths, List<_Thrown>) _match(
    CatchClause clause,
    List<Element> variables,
    List<_Thrown> thrown,
  ) {
    final library = element.library;
    final type = clause.exceptionType?.type;
    final every =
        type == null ||
        library.typeSystem.isSubtypeOf(library.typeProvider.objectType, type);
    final _Paths accepted = [], unknown = [];
    final others = <_Thrown>[];
    for (final (block, values, failure) in thrown) {
      if (every ||
          failure != null &&
              library.typeSystem.isSubtypeOf(
                sources._failures.of(failure, library).type,
                type,
              )) {
        accepted.add((block, values));
      } else if (failure == null) {
        unknown.add((block, values));
      } else {
        others.add((block, values, failure));
      }
    }
    if (unknown.isNotEmpty) {
      final values = _joinPaths(variables, unknown);
      final test = _hasType(.of(_Value.managed, _thrown(values).object), type!);
      final yes = _block(), no = _block();
      _current.end = Branch(test, Edge(yes.id), Edge(no.id));
      accepted.add((yes, values));
      others.add((no, values, null));
    }
    return (accepted, others);
  }

  bool _clause(CatchClause clause, _Caught caught) {
    final outer = _caught;
    _caught = caught;
    final parameter = clause.exceptionParameter?.declaredFragment?.element;
    if (parameter != null) {
      final value = _Typed.of(_Value.managed, caught.object);
      _initialize(parameter, _refined(value, parameter.type));
    }
    if (clause.stackTraceParameter case final node?) {
      _bindTrace(node, caught.trace);
    }
    final returns = _statement(clause.body);
    _caught = outer;
    return returns;
  }
}
