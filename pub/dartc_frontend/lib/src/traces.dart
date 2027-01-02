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
    return _traced(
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
    return _traced(
      StaticCall(
        id,
        const [],
        signature: sources._callSignature([], _Value.managed),
      ),
    );
  }

  /// Makes every throw of the program record a trace.
  void _readTraces() => sources.readsTraces = true;

  _Typed _functionNames() {
    sources._readsNames = true;
    return _integer(_define(FunctionNames()));
  }

  _Typed _keepsTraces() {
    _readTraces();
    return _flag(true);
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

extension on LibraryMir {
  /// Whether calls have lines, for traces or only for a file.
  bool get _hasLines => tracesErrors || notesLines;
}

/// The elements that have calls with lines.
final class _Lined({required final bool hidesStarts}) {
  final _names = <Element, Declaration>{};

  /// What a trace tells of each, by what names it in a [SourceLine]. That is the
  /// same whatever types a function is built for.
  final frames = <Declaration, String>{};

  Declaration nameOf(Element element, Source source) {
    if (_names[element] case final name?) return name;
    final frame = _frame(element, source, hidesStarts: hidesStarts);
    final name = Declaration(library: 'dartc:read', name: frame);
    frames[name] = frame;
    return _names[element] = name;
  }
}

/// What a trace with lines tells of a call in [element]: its name and its
/// [source], which lack the line and a parenthesis, or nothing where it leaves
/// the call out. It [hidesStarts] of bodies if it tells who waits for them.
String _frame(Element element, Source source, {bool hidesStarts = true}) {
  if (hidesStarts && '${element.library.uri}' == 'dart:async') {
    switch (element.name) {
      // What only starts an `async` body.
      case '_begin':
        return '';
      case '_resumed':
        return goesOn;
    }
  }
  final name = _label(element);
  if (name.isEmpty) return name;
  // A part is a source of its own.
  return '$name (${source.file.uri}';
}

/// How a stack trace names [element], or nothing for what records the trace.
String _label(Element element) {
  final owner = element.enclosingElement;
  return switch (element) {
    LocalFunctionElement(:final name) =>
      '${_label(element.owner)}.${name.isEmpty ? '<anonymous closure>' : name}',
    ConstructorElement() => element.displayName,
    ExecutableElement(:final displayName) when owner is InstanceElement =>
      (owner.name == '_CallTrace' || owner.name == '_LineTrace') &&
              owner.library.isDartCore
          ? ''
          : '${owner.name}.$displayName',
    // A closure in what a field starts with.
    FieldElement(:final name) when owner is InstanceElement =>
      '${owner.name}.$name',
    _ => element.name ?? '',
  };
}
