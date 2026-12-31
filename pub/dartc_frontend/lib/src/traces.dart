part of '../dartc_frontend.dart';

/// Stack traces. Every throw records one if some code of the program can read
/// it. Otherwise no trace of them is left.
/// [Throw](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L11749-L11792)
extension on _Builder {
  LibraryElement get _core => model.objectType.element.library;

  _Typed _coreCall(String name, List<_Typed> args) =>
      _staticCall(_Routine(_core.getTopLevelFunction(name)!, const []), args);

  /// Calls [service], which cannot throw. It is a call of the function that
  /// [emit] writes in a program that reads traces, and null in another.
  ValueId _traceCall(
    Declaration service,
    List<ValueId> words,
    _Typed Function(_Builder f, List<_Typed> arguments) emit,
  ) {
    final kinds = [for (final _ in words) _Value.managed];
    _deferred(
      service,
      kinds,
      _Value.managed,
      (f, arguments) =>
          f.sources._recordsThrows ? f._toGeneral(emit(f, arguments)) : f._null,
    );
    return _define(
      StaticCall(
        service,
        words,
        signature: sources._callSignature(kinds, _Value.managed),
      ),
    );
  }

  /// The trace of a throw of [object]: the one that is [given], or else one
  /// of the calls around this place.
  ValueId _traceOf(ValueId object, [ValueId? given]) =>
      _traceCall(recordTrace, [object, given ?? _null.word], (f, arguments) {
        final [object, given] = arguments;
        final trace = f._coreCall('_traceFrom', [
          given,
          _integer(f._define(FrameRecord())),
        ]);
        f._recordFirst(object.word, trace);
        return trace;
      });

  /// An object of a class that extends Error keeps the trace of its first
  /// throw.
  void _recordFirst(ValueId object, _Typed trace) {
    final record = _core.getClass('Error')!.getMethod('_record')!;
    final own = _covered(
      (c) => c.layers.any((l) => l.type.element == record.enclosingElement),
    );
    if (own.isEmpty) return;
    final tag = _define(ValueTag(object, _tags));
    late final OpenBlock stored;
    _onTag(tag, [for (final c in own) c.tag], () {
      _staticCall(_Routine(record, const []), [
        .of(_Instances(own), object),
        trace,
      ]);
      stored = _current;
    });
    _joinPaths(const [], [(stored, const []), (_current, const [])]);
  }

  /// Leaves [trace] for the handler that gets the object of a throw.
  void _keepTrace(ValueId trace) => _traceCall(keepTrace, [
    trace,
  ], (f, arguments) => f._coreCall('_keepTrace', arguments));

  ValueId _keptTrace() =>
      _traceCall(keptTrace, const [], (f, _) => f._coreCall('_keptTrace', []));

  /// The object that a failed check throws. It is the same constant for every
  /// check, except where it can keep a trace.
  ValueId _failed(_Failure failure) {
    final constant = sources._failures.object(failure, library);
    final id = _Failures.declaration(failure);
    _deferred(id, const [], _Value.managed, (f, _) {
      final cls = f.sources._failures.of(failure, f.library);
      return f.sources._recordsThrows
          ? f
                ._newObject(cls, {
                  for (final field in cls.fields.keys)
                    if (failure.message case final text?
                        when field.field.name == 'message')
                      field: f._text(text),
                })
                .as(_Value.managed)
          : .of(_Value.managed, f._define(constant));
    });
    return _define(
      StaticCall(
        id,
        const [],
        signature: sources._callSignature([], _Value.managed),
      ),
    );
  }

  /// Makes every throw of the program record a trace.
  void _readTraces() => sources.readsTraces = true;

  /// The calls that have not returned, whose lines a trace of them needs.
  _Typed _frameRecord() {
    sources._takesTraces = true;
    return _integer(_define(FrameRecord()));
  }

  _Typed _functionNames() {
    sources._readsNames = true;
    return _integer(_define(FunctionNames()));
  }

  _Typed _keepsTraces() {
    _readTraces();
    return _flag(true);
  }

  /// Whether the program records traces, which is known once all of it is.
  _Typed _tracesRead() {
    const id = Declaration(library: 'dartc:runtime', name: 'readsTraces');
    _deferred(
      id,
      const [],
      _Value.boolean,
      (f, _) => f._flag(f.sources._recordsThrows),
    );
    final call = StaticCall(
      id,
      const [],
      signature: sources._callSignature([], _Value.boolean),
    );
    return .of(_Value.boolean, _define(call));
  }

  Never _throwAgain(List<_Typed> args) {
    final [object, trace] = [for (final a in args) _toGeneral(a).word];
    _throw((object: object, trace: _traceOf(object, trace)));
    throw const _Abrupt();
  }

  /// The parameter of a clause that takes the trace.
  void _bindTrace(Node node, ValueId trace) {
    _seeAt(node);
    _readTraces();
    final parameter = source.variableAt(node);
    _initialize(
      parameter,
      _refined(.of(_Value.managed, trace), parameter.type),
    );
  }
}

/// What a trace tells of a call of [element]: its name and the source that has
/// it, or nothing where it leaves the call out. A file is told by its name
/// alone, so that the same sources give the same bytes wherever they lie.
String _frame(ExecutableElement element) {
  final name = _label(element);
  if (name.isEmpty || name == _goesOn) return name;
  // A part is a source of its own. Both are ASCII, which is all that the table
  // of names holds.
  final source = element.source.file.uri;
  final from = source.isScheme('file') ? source.path.split('/').last : source;
  return '$name ($from)';
}

/// The name of a function that makes a body go on after a wait, where a trace
/// goes from the calls to what waits for the body.
const _goesOn = '\x02';

bool _isAsync(Element element) => '${element.library.uri}' == 'dart:async';

/// How a stack trace names [element], or nothing for what records the trace.
String _label(Element element) {
  final owner = element.enclosingElement;
  return switch (element) {
    LocalFunctionElement(:final name) =>
      '${_label(element.owner)}.${name.isEmpty ? '<anonymous closure>' : name}',
    ConstructorElement() => element.displayName,
    // What only starts an `async` body, and what makes one go on.
    ExecutableElement(name: '_begin') when _isAsync(element) => '',
    MethodElement(name: '_take') when _isAsync(element) => switch (owner) {
      InterfaceElement(name: '_Waiting') => _goesOn,
      _ => '${owner?.name}._take',
    },
    MethodElement(name: '_step') when _isAsync(element) => switch (owner) {
      InterfaceElement(name: '_Generator') => _goesOn,
      _ => '${owner?.name}._step',
    },
    ExecutableElement(:final displayName) when owner is InstanceElement =>
      owner.name == '_CallTrace' && owner.library.isDartCore
          ? ''
          : '${owner.name}.$displayName',
    // A closure in what a field starts with.
    FieldElement(:final name) when owner is InstanceElement =>
      '${owner.name}.$name',
    _ => element.name ?? '',
  };
}
