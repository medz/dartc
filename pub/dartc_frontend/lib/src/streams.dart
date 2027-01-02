part of '../dartc_frontend.dart';

/// Functions with `async*`, and loops over the events of a stream.
extension on _Builder {
  /// Builds [id], which is one of the functions for a body with `async*`.
  MirFunction asynchronousGenerator(Declaration id, List<_Kind> types) {
    final element = [_elementOf(model.streamElement)];
    if (sources._parts[id] == null) {
      final values = _beginWithin(types);
      final stream = _classLike('_GeneratedStream', element.single);
      final kind = _fieldNamed(stream, '_body').kind as _Suspended;
      final call = _activate(.body, id, values, kind);
      _exit(_as(_createOwn('_GeneratedStream', element, [call]), _result));
      return _finish(id);
    }
    _last = types.last.lanes.length;
    final generator = _kindOfOwn('_Generator', element.single);
    _generator = _parameters(types, _Value.nullValue).last.as(generator);
    _body();
    return _finish(id);
  }

  /// Adds to the stream of an `async*` function what [node] gives.
  bool _add(Node node) {
    final type = _elementOf(model.streamElement),
        element = [type],
        generator = _generator!;
    if (source.kind(node) == .yielding) {
      final value = _evaluated(source.left(node), type);
      _callOwn('_yieldValue', element, [generator, value]);
      _traced(Suspend(_null.word));
    } else {
      final given = _expression(source.left(node));
      final streams = model.streamType(type);
      final stream = _checked(
        streams,
        given,
        own: source.type(source.left(node)),
      );
      final stops = _callOwn('_stopsFirst', element, [generator]);
      _choose(stops.word, () {
        _traced(Suspend(_null.word));
        return _null;
      }, () => _null);
      _goOnUnlessCanceled();
      final end = _callOwn('_yieldAll', element, [generator, stream]);
      _resumed(end, model.voidType);
    }
    _goOnUnlessCanceled();
    return false;
  }

  /// Returns if the listener of the `async*` function has canceled.
  void _goOnUnlessCanceled() {
    final element = _elementOf(model.streamElement);
    final canceled = _isOver(_generator!, '_Generator', element);
    final leave = _block(), stay = _block();
    _current.end = Branch(canceled, Edge(leave.id), Edge(stay.id));
    _current = leave;
    _exit(_null);
    _current = stay;
  }

  /// The field [name] of [object], whose class the libraries keep private.
  _Typed _readOwn(_Typed object, String name) {
    final cls = (object.kind as _Instances).classes.single;
    return _readField(object.word, _fieldNamed(cls, name));
  }

  /// Whether no more events come to [subscription], an object of the libraries'
  /// class [name] for events of [type].
  ValueId _isOver(_Typed subscription, String name, DartType type) => _withOwn(
    name,
    type,
    model.boolType,
    [subscription],
    (f, args, cls) =>
        f._readField(args.single.word, f._fieldNamed(cls, '_isOver')),
    what: 'isOver',
  ).word;

  /// [Asynchronous for-in](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L18585-L18682)
  /// Runs [body] for each of the [events]. The subscription is paused while
  /// the body waits for something else.
  bool _eachEvent(
    Node node,
    Node events,
    bool Function(_Typed value, DartType type) body,
  ) {
    final own = scope.resolve(source.type(events));
    final type = own is InterfaceType
        ? own.asInstanceOf(model.streamElement)?.typeArguments.single
        : null;
    final element = type ?? model.dynamicType;
    final stream = _checked(
      model.streamType(element),
      _expression(events),
      own: own,
    );
    final all = _createOwn('_LoopEvents', [element], [stream]);
    return _withFinally(
      _modified(node),
      () => _loop(
        node,
        () => body(
          _send(all, _message(.getter, 'current'), const [], element),
          element,
        ),
        () {
          final next = _callOwn('_nextRound', [element], [all]);
          final done = _Typed.of(next.kind, _traced(Suspend(next.word)));
          // There is an event unless the stream is over. Only then the future
          // tells whether the loop ends or throws.
          final more = _choose(
            _isOver(all, '_LoopEvents', element),
            () => _callOwn('_received', [model.boolType], [done]),
            () => _flag(true),
          );
          return _decision(more.word);
        },
      ),
      () {
        _choose(_isOver(all, '_LoopEvents', element), () => _null, () {
          final canceled = _send(
            all,
            _message(.method, 'cancel'),
            const [],
            model.futureDynamicType,
          );
          _waitFor(canceled, model.dynamicType);
          return _null;
        });
        return false;
      },
    );
  }
}
