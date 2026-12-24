part of 'async.dart';

/// A stream made from the events of another one, anew for each listener.
final class _DerivedStream<S, T>(
  final Stream<S> _source,
  final _Derivation<S, T> Function(
    void Function(T event)? onData,
    Function? onError,
    void Function()? onDone,
    bool cancelsOnError,
  )
  _subscribe,
) extends Stream<T> {
  @override
  bool get isBroadcast => _source.isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _subscribe(onData, onError, onDone, cancelOnError ?? false)
        .._start(_source);
}

/// Listens to a stream and turns its events into others at once.
abstract base class _Derivation<S, T>(
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Subscription<T> {
  late final StreamSubscription<S> _source;

  void _start(Stream<S> source) => _source = source.listen(
    (value) {
      try {
        _onSourceData(value);
      } catch (error, stackTrace) {
        _addError(_intercept(_zone, error, stackTrace));
      }
    },
    onError: (Object error, StackTrace stackTrace) =>
        _onSourceError(AsyncError(error, stackTrace)),
    onDone: _onSourceDone,
  );

  /// Handles an event of the source. An error that this throws is an event.
  void _onSourceData(S value);

  void _onSourceError(AsyncError error) => _addError(error);

  void _onSourceDone() => _close();

  /// Ends this stream before its source.
  void _end() {
    final canceled = _source.cancel();
    _close();
    if (!_isOver) _ended = canceled;
  }

  /// The cancellation of a source that this stream does not wait for.
  Future<void>? _ended;

  @override
  bool get _hasSource => true;

  @override
  void _pauseSource() => _source.pause();

  @override
  void _resumeSource() => _source.resume();

  @override
  Future<void>? _cancelSource() => _ended ?? _source.cancel();
}

final class _Where<T>(
  final bool Function(T event) _test,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  @override
  void _onSourceData(T value) {
    if (_test(value)) _add(value);
  }
}

final class _Map<S, T>(
  final T Function(S event) _convert,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  @override
  void _onSourceData(S value) => _add(_convert(value));
}

final class _Cast<S, T>(
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  @override
  void _onSourceData(S value) => _add(value as T);
}

final class _Expand<S, T>(
  final Iterable<T> Function(S event) _convert,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  @override
  void _onSourceData(S value) => _convert(value).forEach(_add);
}

final class _HandleError<T>(
  final Function _handler,
  final bool Function(dynamic error)? _test,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  @override
  void _onSourceData(T value) => _add(value);

  @override
  void _onSourceError(AsyncError error) {
    final test = _test;
    try {
      if (test == null || test(error.error)) {
        _callErrorHandler<void>(_zone, _handler, error);
        return;
      }
    } catch (thrown, stackTrace) {
      return _addError(
        identical(thrown, error.error) ? error : AsyncError(thrown, stackTrace),
      );
    }
    _addError(error);
  }
}

final class _Take<T>(
  var int _left,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  @override
  void _start(Stream<T> source) {
    super._start(source);
    if (_left > 0) return;
    // The listener gets its subscription before the end.
    _ended = _source.cancel();
    _put(_Event(.done, null, null));
  }

  @override
  void _onSourceData(T value) {
    if (_left == 0) return;
    _add(value);
    if (--_left == 0) _end();
  }
}

final class _TakeWhile<T>(
  final bool Function(T event) _test,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  @override
  void _onSourceData(T value) {
    final bool isTaken;
    try {
      isTaken = _test(value);
    } catch (error, stackTrace) {
      _addError(_intercept(_zone, error, stackTrace));
      return _end();
    }
    isTaken ? _add(value) : _end();
  }
}

final class _Skip<T>(
  var int _left,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  @override
  void _onSourceData(T value) => _left == 0 ? _add(value) : _left--;
}

final class _SkipWhile<T>(
  final bool Function(T event) _test,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  var _isSkipping = true;

  @override
  void _onSourceData(T value) {
    if (_isSkipping) {
      _isSkipping = false;
      if (_test(value)) {
        _isSkipping = true;
        return;
      }
    }
    _add(value);
  }
}

final class _Distinct<T>(
  final bool Function(T previous, T next)? _equals,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  /// The event before, or this object if there was none.
  late Object? _previous = this;

  @override
  void _onSourceData(T value) {
    final previous = _previous;
    if (!identical(previous, this)) {
      final equals = _equals;
      if (equals == null ? previous == value : equals(previous as T, value)) {
        return;
      }
    }
    _previous = value;
    _add(value);
  }
}

final class _AsyncMap<S, T>(
  final FutureOr<T> Function(S event) _convert,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  @override
  void _onSourceData(S value) {
    final result = _convert(value) as Object?;
    if (result is! Future<T>) return _add(result as T);
    _source.pause();
    _watch(
      result,
      (value) {
        _add(value);
        _source.resume();
      },
      (error) {
        _addError(error);
        _source.resume();
      },
    );
  }
}

final class _AsyncExpand<S, T>(
  final Stream<T>? Function(S event) _convert,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  /// The stream for the last event, whose end resumes the source.
  StreamSubscription<T>? _inner;

  @override
  void _onSourceData(S value) {
    final stream = _convert(value);
    if (stream == null) return;
    _source.pause();
    _inner = stream.listen(
      _add,
      onError: (Object error, StackTrace stackTrace) =>
          _addError(AsyncError(error, stackTrace)),
      onDone: () {
        _inner = null;
        _source.resume();
      },
    );
  }

  @override
  void _pauseSource() => (_inner ?? _source).pause();

  @override
  void _resumeSource() => (_inner ?? _source).resume();

  @override
  Future<void>? _cancelSource() {
    final inner = _inner?.cancel();
    final outer = super._cancelSource();
    return inner == null
        ? outer
        : inner.whenComplete(() => outer as FutureOr<void>);
  }
}

final class _Timeout<T>(
  final Duration _limit,
  final void Function(EventSink<T> sink)? _onTimeout,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<T, T> {
  Timer? _timer;

  @override
  void _start(Stream<T> source) {
    super._start(source);
    _restart();
  }

  void _restart() {
    _timer?.cancel();
    _timer = Timer(_limit, _expire);
  }

  void _expire() {
    final callback = _onTimeout;
    if (callback == null) {
      return _addError(
        AsyncError(
          TimeoutException('No stream event', _limit),
          StackTrace.current,
        ),
      );
    }
    final sink = _DerivationSink(this);
    try {
      _zone.runUnary(callback, sink);
    } catch (error, stackTrace) {
      _addError(AsyncError(error, stackTrace));
    }
    sink._target = null;
  }

  @override
  void _onSourceData(T value) {
    _restart();
    _add(value);
  }

  @override
  void _onSourceError(AsyncError error) {
    _restart();
    _addError(error);
  }

  @override
  void _pauseSource() {
    _timer?.cancel();
    super._pauseSource();
  }

  @override
  void _resumeSource() {
    super._resumeSource();
    _restart();
  }

  @override
  Future<void>? _cancelSource() {
    _timer?.cancel();
    return super._cancelSource();
  }
}
