part of '../dartc_frontend.dart';

// What `dart:ffi` keeps in a message, in words: how much it takes, which
// callback it is for, and then the arguments.
const _messageHeader = 2;

/// Functions of the program that C calls. What C enters for one is a function
/// that follows from its native type: it makes values of what C passes.
extension on _Builder {
  /// What a function of the type [native] is in Dart.
  FunctionType _calledFromC(FunctionType native) {
    final foreign = sources.foreign!;
    DartType held(DartType type) {
      if (_isForeignObject(type)) return type;
      if (_ffi(type, 'Handle')) {
        return model.objectQuestionType;
      }
      if (_ffi(type, 'Void')) return model.voidType;
      if (_ffi(type, 'Bool')) return model.boolType;
      return switch (foreign.storage(type)?.format) {
        .signed || .unsigned => model.intType,
        .floating => model.doubleType,
        _ => throw const _OutsideSlice(),
      };
    }

    return model.functionType(held(native.returnType), [
      for (final p in native.formalParameters) held(p.type),
    ]);
  }

  /// How C passes a value of [type].
  _Kind _fromCKind(DartType type) => _isForeignObject(type)
      ? _Value.address
      : _isObject(type)
      ? _Value.integer
      : _declared(type)!;

  /// Defines what C enters for a function of the type [native]. With
  /// [hasContext] the last value that [emit] gets is the address of the words
  /// that belong to the callback. A [heapless] function uses nothing that
  /// belongs to an isolate, and any other one of a library takes its turn among
  /// the exports.
  Declaration _entry(
    String name,
    FunctionType native, {
    required bool hasContext,
    EntryIsolate isolate = .current,
    Heapless? heapless,
    required void Function(_Builder, FunctionType, List<_Typed>) emit,
  }) {
    final type = _calledFromC(native);
    final prototype = sources.foreign!.lookup(native, type, callback: true);
    if (prototype == null) throw const _OutsideSlice();
    final Declaration id = Declaration(
      library: 'dartc:callbacks',
      name: '$name ${native.key}',
    );
    sources.entries[id] = (
      prototype: hasContext ? prototype.withContext() : prototype,
      isolate: isolate,
      heapless: heapless,
    );
    final kinds = [
      for (final p in type.formalParameters) _fromCKind(p.type),
      if (hasContext) _Value.integer,
    ];
    _deferred(id, kinds, _fromCKind(type.returnType), (f, words) {
      emit(f, type, words);
      return null;
    });
    return id;
  }

  /// The word that C gets if the function throws, which the program gave as
  /// the constant [node].
  int _failure(Node? node) {
    final constant = node == null
        ? null
        : source.constant(source.named(node).$2);
    return switch (constant) {
      null => 0,
      Constant(:final floating?) => _doubleBits(floating),
      Constant(:final boolean?) => boolean ? 1 : 0,
      Constant(:final integer?) => integer,
      _ => throw const _OutsideSlice(),
    };
  }

  static int _doubleBits(double value) =>
      (ByteData(8)..setFloat64(0, value)).getInt64(0);

  /// A callback for the current thread, which C calls like any function. One
  /// that needs nothing but its code has an entry of its own, unless C has to
  /// lead to one of several isolates.
  _Typed _localCallback(
    FunctionType native,
    _Typed function,
    int failure, {
    required bool isCallable,
  }) {
    if (!sources.isLibrary) _define(StaticCall(claimCallbacks, const []));
    final entry = _knownEntry(native, function, failure);
    if (entry == null) {
      if (!isCallable) throw const _OutsideSlice();
      return _callOwn(
        '_openLocal',
        [native],
        [function, _number(failure), _codeOf(_localEntry(native, function))],
      );
    }
    final (shared, own) = isCallable
        ? ('_openDirect', '_openLocal')
        : ('_functionAt', '_functionFor');
    final target = objects.ownFunction(shared, [native]);
    return _defer(
      Declaration(library: 'dartc:callbacks', name: '$shared ${entry.name}'),
      [function],
      _declared(target.returnType)!,
      (f, given) => f.sources._startsIsolates
          ? f._callOwn(
              own,
              [native],
              [
                given.single,
                f._number(failure),
                f._codeOf(f._localEntry(native, function)),
              ],
            )
          : f._callOwn(shared, [native], [f._codeOf(entry)]),
    );
  }

  _Typed _codeOf(Declaration function) =>
      _integer(_define(FunctionReference(function)));

  /// What [function] calls, if that is known and needs nothing but its code.
  _Target? _staticTarget(_Typed function) => switch (function.kind) {
    _Functions(targets: [final target])
        when target.bound == null &&
            !target.isShared &&
            (target.element is! LocalFunctionElement ||
                closures.captures(target.routine).isEmpty) =>
      target,
    _ => null,
  };

  Declaration? _knownEntry(FunctionType native, _Typed function, int failure) {
    final target = _staticTarget(function);
    if (target == null) return null;
    return _entry(
      '${target.routine.declaration.name}.${target.tag} or $failure',
      native,
      hasContext: false,
      emit: (f, type, words) => f._answer(
        type,
        words,
        () => f
            ._functionObject(target, target.arguments, const [])
            .typed(f._typeOfTarget(target)),
        () => f._literal(failure),
      ),
    );
  }

  /// What C enters for functions like [function]. One can take less than any
  /// object that C has a handle for, so its type tells what to check.
  Declaration _localEntry(FunctionType native, _Typed function) {
    final own = function.type;
    final taken =
        own is FunctionType &&
            _calledFromC(native).formalParameters.any((p) => _isObject(p.type))
        ? own
        : null;
    return _entry(
      taken == null ? 'call' : 'call ${taken.key}',
      native,
      hasContext: true,
      isolate: .ofContext,
      emit: (f, type, words) {
        final index = f._integer(f._define(ReadCell(words.last.word, 1)));
        _Typed callback(String field) =>
            f._readForeign(f._callOwn('_callbackAt', const [], [index]), field);
        f._answer(
          type,
          words,
          () =>
              callback('_function')
                  .as(f._declared(taken ?? type)!)
                  .typed(taken ?? type),
          () => callback('_failure').word,
        );
      },
    );
  }

  /// Gives C what the function gives for the arguments [words], or the word
  /// [failure] if it throws.
  void _answer(
    FunctionType type,
    List<_Typed> words,
    _Typed Function() function,
    ValueId Function() failure,
  ) {
    if (!sources.isLibrary) _define(StaticCall(checkCallbackThread, const []));
    _Typed none() => switch (type.returnType) {
      VoidType() => _zero(_result),
      final given when !_ffi(given, 'Pointer') && _isForeignObject(given) =>
        .of(_result, _emptyCompound(given)),
      _ => .of(_result, failure()),
    };
    _untilOver(
      none,
      () {
        _normal(() {
          final result = _callFunction(function(), [
            for (final (i, p) in type.formalParameters.indexed)
              (name: null, value: _fromC(words[i].word, p.type)),
          ], type.returnType);
          _end(switch (type.returnType) {
            VoidType() => _zero(_result),
            final given when _isObject(given) => _callOwn(
              '_newLocal',
              const [],
              [result],
            ),
            _ => _as(result, _result),
          });
        });
      },
      (caught) {
        _end(
          _isObject(type.returnType)
              ? _callOwn('_thrownHandle', const [], [
                  .of(_Value.managed, caught.object),
                  .of(_Value.managed, caught.trace),
                ])
              : none(),
        );
      },
    );
  }

  /// The address of a struct or union without any bit. In a library the event
  /// loop can run after this function and before C has it.
  ValueId _emptyCompound(DartType type) => _define(
    PayloadOf(
      _define(
        NewByteList(
          sources._byteList,
          _number(_sizeOf(type)).word,
          storage: sources.isLibrary ? .heap : .unlessEscaping,
          named: true,
        ),
      ),
    ),
  );

  /// A callback that any thread calls to send its arguments here.
  _Typed _listener(FunctionType native, _Typed function) => _callOwn(
    '_openListener',
    [native],
    [function, _codeOf(_reader(native)), _codeOf(_sender(native))],
  );

  /// As [_wordFunction] for what sends objects of C to a port.
  _Typed _senderFor(FunctionType native, _Typed function) {
    sources.receivesFromC = true;
    return _wordFunction(native, function, .current);
  }

  /// Code that C calls with words, which the static [function] gets.
  _Typed _wordFunction(
    FunctionType native,
    _Typed function,
    EntryIsolate isolate, {
    Heapless? heapless,
  }) {
    final target = (function.kind as _Functions).targets.single;
    // What serves these belongs to a command.
    if (sources.isLibrary && heapless == null) throw const _OutsideSlice();
    if (isolate == .fresh) sources.startsIsolates = true;
    if (isolate == .ofThread) sources.servesHandles = true;
    final Declaration(:library, :name) = target.routine.declaration;
    final entry = _entry(
      '$library $name',
      native,
      hasContext: false,
      isolate: isolate,
      heapless: heapless,
      emit: (f, type, words) {
        final result = f._callFunction(
          f._functionObject(target, target.arguments, const []),
          [
            for (final word in words)
              (name: null, value: f._integer(word.word)),
          ],
          target.routine.returnType,
        );
        f._end(.of(f._result, result.word));
      },
    );
    return _codeOf(entry);
  }

  /// Where each argument starts in a message, in words, and how many words
  /// all take.
  (List<int>, int) _places(FunctionType type) {
    var words = _messageHeader;
    final places = <int>[];
    for (final p in type.formalParameters) {
      places.add(words);
      words += _isAggregate(p.type) ? (_sizeOf(p.type) + 7) >> 3 : 1;
    }
    return (places, words);
  }

  bool _isAggregate(DartType type) =>
      _isForeignObject(type) && !_ffi(type, 'Pointer');

  /// Runs on the thread of C, which no isolate knows of. It may use nothing of
  /// the program but memory that does not belong to the collector.
  Declaration _sender(FunctionType native) => _entry(
    'send',
    native,
    hasContext: true,
    heapless: .inThread,
    emit: (f, type, words) {
      // A handle belongs to the thread that made it.
      if (type.returnType is! VoidType ||
          type.formalParameters.any((p) => _isObject(p.type))) {
        throw const _OutsideSlice();
      }
      final (places, count) = _places(type);
      final context = words.last.word;
      final mailbox = f._integer(f._define(ReadCell(context, 2)));
      final size = f._number(8 * count);
      final message = f._callOwn('reserveMessage', const [], [mailbox, size]);
      // Nobody gets it any more.
      if (f.sources._endsLibrary) {
        f._onTrue(f._define(f._isZero(message.word)), () {
          f._end(f._zero(f._result));
        });
      }
      f._define(WriteCell(message.word, 1, f._define(ReadCell(context, 1))));
      for (final (i, p) in type.formalParameters.indexed) {
        final word = words[i].word;
        if (!_isAggregate(p.type)) {
          f._define(WriteCell(message.word, places[i], word));
          continue;
        }
        final zero = f._literal(0), none = f._null.word;
        f._move(
          (owner: none, address: message.word),
          f._literal(8 * places[i]),
          (owner: none, address: word),
          zero,
          f._literal(_sizeOf(p.type)),
        );
      }
      f._callOwn('postMessage', const [], [mailbox, message, size]);
      f._end(f._zero(f._result));
    },
  );

  /// Calls a function with the arguments in a message.
  Declaration _reader(FunctionType native) {
    final type = _calledFromC(native);
    final Declaration id = Declaration(
      library: 'dartc:callbacks',
      name: 'read ${native.key}',
    );
    final kinds = [_declared(type)!, _Value.integer];
    _deferred(id, kinds, _Value.managed, (f, given) {
      final [function, message] = given;
      final (places, _) = _places(type);
      f._callFunction(function, [
        for (final (i, p) in type.formalParameters.indexed)
          (
            name: null,
            value: f._fromC(
              _isAggregate(p.type)
                  ? f._define(IntAdd(message.word, f._literal(8 * places[i])))
                  : f._define(ReadCell(message.word, places[i])),
              p.type,
            ),
          ),
      ], type.returnType);
      return f._null;
    });
    return id;
  }

  /// Lets a [_reader] read a message.
  _Typed _deliver(List<_Typed> args) {
    final [reader, function, message] = args;
    _called(
      Invoke(_as(reader, _Value.integer).word, [
        _as(function, _declared(model.functionClass)!).word,
        message.word,
      ], signature: .lanes(const [.pointer, .word], const [.general])),
    );
    return _null;
  }
}
