part of '../dartc_frontend.dart';

/// A `Suspended` of `primitives.dart`: the call of a body that has not begun
/// or has stopped. It goes on with a value of the kind [passed] and gives one
/// of the kind [result].
final class _Suspended(final _Kind passed, final _Kind result)
    implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = 'Suspended<${passed.key},${result.key}>';

  @override
  bool operator ==(Object other) => other is _Suspended && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// The functions that one which can suspend becomes, besides the one that its
/// callers know. With `async` that one begins with the call of [body]. With
/// `sync*` it gives an iterable with the call of [start], which makes a call of
/// [body] for each iterator.
/// [Generators](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12787-L12830)
enum _Part() {
  start,
  body,
}

/// The function of the libraries that runs everything scheduled.
const _eventLoop = 'runEventLoop';

extension on _Builder {
  /// Lets the [body], which has the [types], go on with what is [passed]. A trace
  /// with lines asks the library who waits for it.
  _Typed _resume(_Typed body, _Typed passed, List<DartType> types) {
    if (_this case final waiter?
        when sources.tracesErrors &&
            '${routine.element.library.uri}' == 'dart:async') {
      return _callOwn('_resumed', types, [waiter, body, passed]);
    }
    final kind = body.kind as _Suspended, activation = body.word;
    final call = Invoke(_define(ReadField(activation, 0)), [
      activation,
      _as(passed, kind.passed).word,
    ], signature: .lanes(const [.pointer, .pointer], kind.result.lanes));
    return .of(kind.result, _called(call));
  }

  /// The call of the [part] of this function that [arguments] are for.
  _Typed _activate(
    _Part part,
    Declaration id,
    List<_Typed> arguments,
    _Suspended kind,
  ) {
    final Declaration target = Declaration(
      library: id.library,
      name: '${id.name}.${part.name}',
    );
    final kinds = [for (final a in arguments) a.kind];
    sources._parts[target] = part;
    sources._enqueue(
      target,
      routine,
      [...kinds, kind.passed],
      [...sources._limitsOf(routine), kind.passed],
      origin,
    );
    final words = _hiddenFor(sources._instances[target]!, routine.types);
    final lanes = [for (final a in arguments.followedBy(words)) ...a.lanes];
    final tag = sources._activationTags[target] ??= sources._tags.take(target);
    return .of(kind, _define(Activate(target, lanes, tag)));
  }

  /// The type that the elements of a generator have, which gives a
  /// [collection].
  /// [Element type](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2167-L2200)
  DartType _elementOf(InterfaceElement collection) {
    var type = model.promoteToNonNull(routine.returnType);
    while (type is InterfaceType && type.isDartAsyncFutureOr) {
      type = model.promoteToNonNull(type.typeArguments.single);
    }
    return type is InterfaceType
        ? type.asInstanceOf(collection)?.typeArguments.single ??
              model.dynamicType
        : model.dynamicType;
  }

  /// Builds [id], which is one of the functions for a body with `sync*`.
  MirFunction generator(Declaration id, List<_Kind> types) {
    final part = sources._parts[id];
    if (part != null) _last = types.last.lanes.length;
    final type = _elementOf(model.iterableElement);
    final iterable = _classLike('GeneratedIterable', type);
    final iterator = _classLike('GeneratedIterator', type);
    final calls = _fieldNamed(iterator, '_body').kind as _Suspended;
    final starts = _fieldNamed(iterable, '_start').kind as _Suspended;
    switch (part) {
      case null:
        final values = _beginWithin(types);
        final start = _activate(.start, id, values, starts);
        _exit(_as(_createOwn('GeneratedIterable', [type], [start]), _result));
      case .start:
        final values = _beginWithin(types, calls);
        final arguments = values.sublist(0, values.length - 1);
        _exit(_activate(.body, id, arguments, calls));
      case .body:
        final last = _parameters(types, _Value.boolean).last;
        _iterator = last.as(_kindOfOwn('GeneratedIterator', type));
        _body();
    }
    return _finish(id);
  }

  _Field _fieldNamed(_Class cls, String name) =>
      cls.fields.entries.firstWhere((f) => f.key.field.name == name).value;

  /// Whether every path through [node] returned.
  bool _yield(Node node) {
    final type = _elementOf(model.iterableElement);
    if (source.kind(node) == .yielding) {
      _suspendWith(_evaluated(source.left(node), type), type);
      return false;
    }
    final own = scope.resolve(_typeOf(source.left(node)));
    final elements = _checked(
      model.iterableType(type),
      _expression(source.left(node)),
      own: own,
    );
    if (own is InterfaceType && own.element != model.iterableElement) {
      return _eachOf(node, elements, own, (value, own) {
        _suspendWith(_checked(type, value, own: own), type);
        return false;
      });
    }
    _yieldAll(elements, type);
    return false;
  }

  /// Has the iterator run the body of [elements] in place of this one until
  /// that ends. Only an object of the same class has one that writes elements
  /// as this one does.
  void _yieldAll(_Typed elements, DartType type) {
    final isGenerated = _withOwn(
      'GeneratedIterable',
      type,
      model.boolType,
      [elements],
      (f, args, cls) {
        final tag = f._tagNumber(cls.tag);
        return f._boolean(f._define(WordEquals(f._tagOf(args.single), tag)));
      },
      what: 'isGenerated',
    );
    _callOwn('_enterBody', [type], [_iterator!, elements, isGenerated]);
    _traced(Suspend(_literal(0), toOne: true));
    _callOwn('_throwFailure', [type], [_iterator!]);
  }

  /// Gives the iterator the next element, a [value] of [type].
  void _suspendWith(_Typed value, DartType type) {
    _withOwn('GeneratedIterator', type, type, [_iterator!, value], (
      f,
      args,
      cls,
    ) {
      final current = f._fieldNamed(cls, '_current');
      f._writeField(args.first.word, current, f._as(args.last, current.kind));
      return args.last;
    }, what: 'setCurrent');
    _traced(Suspend(_literal(1), toOne: true));
  }

  /// Runs what the program scheduled, if anything in it can. Gives the exit code
  /// of the process.
  _Typed _runEvents() => _defer(
    Declaration(library: 'dartc:runtime', name: 'runEvents'),
    const [],
    _Value.integer,
    (f, _) => sources._schedules
        ? f._callOwn(_eventLoop, const [], const [])
        : f._number(0),
  );

  _Typed _callOwn(String name, List<DartType> types, List<_Typed> arguments) {
    final target = objects.ownFunction(name, types);
    return _staticCall(target, [
      for (final (i, p) in target.element.formalParameters.indexed)
        _passedAs(target.typeOf(p), arguments[i]),
    ]);
  }

  /// The type of the object that the future of this function completes with.
  DartType get _futureType {
    DartType valueOf(DartType type) => switch (type) {
      VoidType() || DynamicType() => type,
      InterfaceType(typeArguments: [final value])
          when type.isDartAsyncFuture || type.isDartAsyncFutureOr =>
        value,
      InterfaceType() when type.isNullable => valueOf(
        model.promoteToNonNull(type),
      ),
      _ => model.objectQuestionType,
    };
    // The normal form of FutureOr<Object> no longer says what it is.
    return routine.resolve(valueOf(routine.element.returnType));
  }

  /// Builds [id], which is one of the functions for a body with `async`.
  MirFunction asynchronous(Declaration id, List<_Kind> types) {
    if (sources._parts[id] == null) {
      final values = _beginWithin(types),
          begin = objects.ownFunction('_begin', [_futureType]);
      final kind = _declared(begin.element.formalParameters.single.type);
      final call = _activate(.body, id, values, kind as _Suspended);
      _told = _start;
      final future = _staticCall(begin, [call]);
      _told = null;
      _isEntry ? _finishVoid() : _exit(_as(future, _result));
      return _finish(id);
    }
    _last = types.last.lanes.length;
    final result = _declared(_futureType) ?? (throw const _OutsideSlice());
    final future = _kindOfOwn('_Future', _futureType);
    _future = _parameters(types, result).last.as(future);
    _body();
    return _finish(id, results: const [.pointer]);
  }

  /// [Await](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16877-L16901)
  _Typed _await(Node operand, DartType type) =>
      _waitFor(_expression(operand), type);

  /// Waits for [value], where the result has the type [type]. One that is no
  /// future stays in the body, which then waits only for its turn.
  _Typed _waitFor(_Typed value, DartType type) {
    type = scope.resolve(type);
    final future = model.futureType(type);
    if (_future case final own?
        when _answerOf(_hasType(value, future)) == false) {
      _traced(Suspend(_callOwn('_nextTurn', [_futureType], [own]).word));
      return value;
    }
    final isFuture = _proves(value, future);
    final source = _callOwn(
      isFuture ? '_awaitedFuture' : '_awaited',
      [type],
      [value],
    );
    return _resumed(source, type);
  }

  /// Stops until the library's future [source] is done.
  _Typed _resumed(_Typed source, DartType type) {
    final done = _traced(Suspend(source.word));
    return _callOwn('_received', [type], [.of(source.kind, done)]);
  }

  /// The object that a return of [expression] settles the future with.
  /// [Return](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L451-L462)
  _Typed _settling(Node expression) {
    final value = _expression(expression), type = _futureType;
    final future = model.futureType(scope.resolve(type));
    final waits = _hasType(value, future);
    return _checked(type, switch (_answerOf(waits)) {
      true => _waitFor(value, type),
      false => value,
      null => _choose(waits, () => _waitFor(value, type), () => value),
    });
  }
}
