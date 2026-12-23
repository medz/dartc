part of 'async.dart';

/// The right to get the events of a stream.
abstract interface class StreamSubscription<T>() {
  Future<void> cancel();
  void onData(void Function(T data)? handleData);
  void onError(Function? handleError);
  void onDone(void Function()? handleDone);
  void pause([Future<void>? resumeSignal]);
  void resume();
  bool get isPaused;
  Future<E> asFuture<E>([E? futureValue]);
}

abstract interface class EventSink<T>() implements Sink<T> {
  @override
  void add(T event);
  void addError(Object error, [StackTrace? stackTrace]);

  @override
  void close();
}

abstract interface class StreamConsumer<S>() {
  Future addStream(Stream<S> stream);
  Future close();
}

abstract interface class StreamSink<S>()
    implements EventSink<S>, StreamConsumer<S> {
  @override
  Future close();
  Future get done;
}

/// Shows only the interface of [Stream] of the stream that it wraps.
class const StreamView<T>(final Stream<T> _stream) extends Stream<T> {
  @override
  bool get isBroadcast => _stream.isBroadcast;

  @override
  Stream<T> asBroadcastStream({
    void Function(StreamSubscription<T> subscription)? onListen,
    void Function(StreamSubscription<T> subscription)? onCancel,
  }) => _stream.asBroadcastStream(onListen: onListen, onCancel: onCancel);

  @override
  StreamSubscription<T> listen(
    void Function(T value)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

/// Asks a stream for one event after the other.
abstract interface class StreamIterator<T> {
  factory(Stream<T> stream) = _StreamIterator<T>;

  Future<bool> moveNext();
  T get current;
  Future cancel();
}

/// Keeps its subscription paused while nobody waits for an event.
base class _StreamIterator<T>(Stream<T> stream) implements StreamIterator<T> {
  /// The stream until this listens to it.
  Stream<T>? _stream = stream;
  StreamSubscription<T>? _subscription;

  /// The future that the next event completes.
  _Future<bool>? _next;
  T? _value;
  var _isOver = false;

  @override
  T get current => _value as T;

  @override
  Future<bool> moveNext() {
    if (_next != null) throw StateError('moveNext is still at work');
    if (_isOver) return _Future.valued(false);
    return _ask(_Future<bool>());
  }

  /// Lets the next event complete [next].
  _Future<bool> _ask(_Future<bool> next) {
    _next = next;
    final subscription = _subscription;
    if (subscription == null || subscription.isPaused) {
      rare();
      _wake(subscription);
    }
    return next;
  }

  void _wake(StreamSubscription<T>? subscription) =>
      subscription == null ? _listen() : subscription.resume();

  void _listen() {
    final stream = _stream!;
    _stream = null;
    void onData(T value) {
      if (!_accept(value)) _subscription!.pause();
    }

    final subscription = _subscription = stream.listen(
      onData,
      onError: (Object error, StackTrace stackTrace) {
        final next = _end();
        _afterCancel(
          _subscription!,
          () => next?._fail(AsyncError(error, stackTrace)),
        );
      },
      onDone: () => _end()?._finish(false),
    );
    if (subscription is _Subscription<T>) subscription._readBy(this, onData);
  }

  /// Gives [value] to who waits for an event. Returns whether somebody waits
  /// for the next, now or because no more come.
  bool _accept(T value) {
    _value = value;
    _take()?._finish(true);
    return _next != null || _isOver;
  }

  _Future<bool>? _take() {
    final next = _next;
    _next = null;
    return next;
  }

  /// Lets go of the last event, and gives the future that waits for the next.
  _Future<bool>? _end() {
    _isOver = true;
    _value = null;
    return _take();
  }

  @override
  Future cancel() {
    if (_isOver) return _Future<void>.valued(null);
    _end()?._settle(false, later: true);
    return _subscription?.cancel() ?? _Future<void>.valued(null);
  }
}
