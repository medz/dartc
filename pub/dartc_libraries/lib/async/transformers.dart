part of 'async.dart';

/// Turns a stream into another one.
abstract interface class StreamTransformer<S, T> {
  const factory(
    StreamSubscription<T> Function(Stream<S> stream, bool cancelOnError)
    onListen,
  ) = _ListenTransformer<S, T>;

  factory fromHandlers({
    void Function(S data, EventSink<T> sink)? handleData,
    void Function(Object error, StackTrace stackTrace, EventSink<T> sink)?
    handleError,
    void Function(EventSink<T> sink)? handleDone,
  }) => _BindTransformer(
    (stream) => _DerivedStream(
      stream,
      (onData, onError, onDone, cancelsOnError) => _Handled(
        handleData,
        handleError,
        handleDone,
        onData,
        onError,
        onDone,
        cancelsOnError,
      ),
    ),
  );

  factory fromBind(Stream<T> Function(Stream<S>) bind) = _BindTransformer<S, T>;

  static StreamTransformer<TS, TT> castFrom<SS, ST, TS, TT>(
    StreamTransformer<SS, ST> source,
  ) => _BindTransformer((stream) => source.bind(stream.cast<SS>()).cast<TT>());

  Stream<T> bind(Stream<S> stream);
  StreamTransformer<RS, RT> cast<RS, RT>();
}

abstract class const StreamTransformerBase<S, T>()
    implements StreamTransformer<S, T> {
  @override
  StreamTransformer<RS, RT> cast<RS, RT>() =>
      StreamTransformer.castFrom<S, T, RS, RT>(this);
}

final class _BindTransformer<S, T>(final Stream<T> Function(Stream<S>) _bind)
    extends StreamTransformerBase<S, T>
    implements StreamTransformer<S, T> {
  @override
  Stream<T> bind(Stream<S> stream) => _bind(stream);
}

final class const _ListenTransformer<S, T>(
  final StreamSubscription<T> Function(Stream<S> stream, bool cancelOnError)
  _onListen,
) extends StreamTransformerBase<S, T> implements StreamTransformer<S, T> {
  @override
  Stream<T> bind(Stream<S> stream) => _ListenStream(stream, _onListen);
}

final class _ListenStream<S, T>(
  final Stream<S> _source,
  final StreamSubscription<T> Function(Stream<S> stream, bool cancelOnError)
  _onListen,
) extends Stream<T> {
  @override
  bool get isBroadcast => _source.isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _onListen(_source, cancelOnError ?? false)
    ..onData(onData)
    ..onError(onError)
    ..onDone(onDone);
}

/// Puts events into the stream that a [_Derivation] makes.
final class _DerivationSink<T>(var _Derivation<Object?, T>? _target)
    implements EventSink<T> {
  var _isClosed = false;

  _Derivation<Object?, T> get _open {
    final target = _target;
    if (target == null || _isClosed) throw StateError('The sink is closed');
    return target;
  }

  @override
  void add(T event) => _open._add(event);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _open._addError(_intercept(Zone._current, error, stackTrace));

  @override
  void close() {
    if (_isClosed) return;
    final target = _open;
    _isClosed = true;
    target._end();
  }
}

/// Gives the events of a stream to callbacks with a sink for the results.
final class _Handled<S, T>(
  final void Function(S data, EventSink<T> sink)? _handleData,
  final void Function(Object, StackTrace, EventSink<T> sink)? _handleError,
  final void Function(EventSink<T> sink)? _handleDone,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<S, T> {
  late final _sink = _DerivationSink<T>(this);

  @override
  void _onSourceData(S value) {
    final handle = _handleData;
    handle == null ? _sink.add(value as T) : handle(value, _sink);
  }

  @override
  void _onSourceError(AsyncError error) {
    final handle = _handleError;
    if (handle == null) return _addError(error);
    try {
      handle(error.error, error.stackTrace, _sink);
    } catch (thrown, stackTrace) {
      _addError(
        identical(thrown, error.error) ? error : AsyncError(thrown, stackTrace),
      );
    }
  }

  @override
  void _onSourceDone() {
    final handle = _handleDone;
    if (handle == null) return _sink.close();
    try {
      handle(_sink);
    } catch (error, stackTrace) {
      _addError(AsyncError(error, stackTrace));
    }
  }
}

/// Pipes the events of a stream through a sink that puts its results in this
/// one.
final class _Piped<T>(
  final EventSink<dynamic> Function(EventSink<T> sink) _mapSink,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Derivation<dynamic, T> {
  late final EventSink<dynamic> _input;

  @override
  void _start(Stream<dynamic> source) {
    _input = _mapSink(_DerivationSink(this));
    super._start(source);
  }

  @override
  void _onSourceData(dynamic value) => _input.add(value);

  @override
  void _onSourceError(AsyncError error) =>
      _guard(() => _input.addError(error.error, error.stackTrace));

  @override
  void _onSourceDone() => _guard(_input.close);

  void _guard(void Function() action) {
    try {
      action();
    } catch (error, stackTrace) {
      _addError(AsyncError(error, stackTrace));
    }
  }
}
