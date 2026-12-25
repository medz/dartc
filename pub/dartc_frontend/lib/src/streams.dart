part of '../dartc_frontend.dart';

/// Functions with `async*`, and loops over the events of a stream.
extension on _Builder {
  /// Builds [id], which is one of the functions for a body with `async*`.
  MirFunction asynchronousGenerator(
    FunctionBody body,
    Declaration id,
    List<_Kind> types,
  ) {
    final element = [_elementOf(library.typeProvider.streamElement)];
    if (sources._parts[id] == null) {
      final values = _beginWithin(types);
      final stream = objects.own('_GeneratedStream', element);
      final kind = _fieldNamed(stream, '_body').kind as _Suspended;
      final call = _activate(.body, id, values, kind);
      _exit(_as(_createOwn('_GeneratedStream', element, [call]), _result));
      return _finish(id);
    }
    _last = types.last.lanes.length;
    final generator = objects.own('_Generator', element);
    _generator = _parameters(
      types,
      _Value.nullValue,
    ).last.as(_Instances([generator]));
    _body(body);
    return _finish(id);
  }

  /// Adds to the stream of an `async*` function what [node] gives.
  bool _add(YieldStatement node) {
    final type = _elementOf(library.typeProvider.streamElement),
        element = [type],
        generator = _generator!;
    if (node.star == null) {
      final value = _evaluated(node.expression, type);
      _callOwn('_yieldValue', element, [generator, value]);
      _define(Suspend(_null.word));
    } else {
      final source = _expression(node.expression);
      final streams = library.typeProvider.streamType(type);
      final stream = _checked(
        streams,
        source,
        source: node.expression.staticType!,
      );
      final stops = _callOwn('_stopsFirst', element, [generator]);
      _choose(stops.word, () {
        _define(Suspend(_null.word));
        return _null;
      }, () => _null);
      _goOnUnlessCanceled();
      final end = _callOwn('_yieldAll', element, [generator, stream]);
      _resumed(end, library.typeProvider.voidType);
    }
    _goOnUnlessCanceled();
    return false;
  }

  /// Returns if the listener of the `async*` function has canceled.
  void _goOnUnlessCanceled() {
    final canceled = _readOwn(_generator!, '_isOver');
    final leave = _block(), stay = _block();
    _current.end = Branch(canceled.word, Edge(leave.id), Edge(stay.id));
    _current = leave;
    _exit(_null);
    _current = stay;
  }

  /// The field [name] of [object], whose class the libraries keep private.
  _Typed _readOwn(_Typed object, String name) {
    final cls = (object.kind as _Instances).classes.single;
    return _readField(object.word, _fieldNamed(cls, name));
  }

  /// [Asynchronous for-in](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18583-L18680)
  /// Runs [body] for each event of [source]. The subscription is paused while
  /// the body waits for something else.
  bool _eachEvent(
    AstNode node,
    Expression source,
    bool Function(_Typed value, DartType type) body,
  ) {
    final provider = library.typeProvider;
    final own = scope.resolve(source.staticType!);
    final type = own is InterfaceType
        ? own.asInstanceOf(provider.streamElement)?.typeArguments.single
        : null;
    final element = type ?? provider.dynamicType;
    final stream = _checked(
      provider.streamType(element),
      _expression(source),
      source: own,
    );
    final events = _createOwn('_LoopEvents', [element], [stream]);
    return _withFinally(
      _modified(node),
      () => _loop(
        node,
        () => body(
          _send(events, _message(.getter, 'current'), const [], element),
          element,
        ),
        () {
          final next = _callOwn('_nextRound', [element], [events]);
          final done = _Typed.of(next.kind, _define(Suspend(next.word)));
          // There is an event unless the stream is over. Only then the future
          // tells whether the loop ends or throws.
          final more = _choose(
            _readOwn(events, '_isOver').word,
            () => _callOwn('_received', [provider.boolType], [done]),
            () => _flag(true),
          );
          return _decision(more.word);
        },
      ),
      () {
        _choose(_readOwn(events, '_isOver').word, () => _null, () {
          final canceled = _send(
            events,
            _message(.method, 'cancel'),
            const [],
            provider.futureDynamicType,
          );
          _waitFor(canceled, provider.dynamicType);
          return _null;
        });
        return false;
      },
    );
  }
}
