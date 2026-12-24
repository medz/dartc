part of 'async.dart';

final class const _EmptyStream<T>.orBroadcast({bool broadcast = true})
    extends Stream<T> {
  this : isBroadcast = broadcast;

  @override
  final bool isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _Subscription(onData, onError, onDone, cancelOnError ?? false)
        .._put(_Event(.done, null, null));
}

/// The elements of an iterable, which each listener iterates anew.
final class _IterableStream<T>(final Iterable<T> _elements) extends Stream<T> {
  @override
  bool get isBroadcast => false;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _IterableSubscription(
    _elements,
    onData,
    onError,
    onDone,
    cancelOnError ?? false,
  ).._schedule();
}

/// Takes the next element when it is time to deliver it.
final class _IterableSubscription<T>(
  var Iterable<T> _elements,
  super.onData,
  super.onError,
  super.onDone,
  super._cancelsOnError,
) extends _Subscription<T> {
  Iterator<T>? _iterator;

  @override
  bool get _hasNext => !_isOver;

  @override
  void _next() {
    final bool hasMore;
    try {
      hasMore = (_iterator ??= _elements.iterator).moveNext();
    } catch (error, stackTrace) {
      return _elementsEnd(AsyncError(error, stackTrace));
    }
    if (!hasMore) return _deliver(_Event(.done, null, null));
    final T value;
    try {
      value = _iterator!.current;
    } catch (error, stackTrace) {
      return _deliver(_Event(.error, null, AsyncError(error, stackTrace)));
    }
    _deliverData(value);
  }

  void _elementsEnd(AsyncError error) {
    _iterator = const Iterable<Never>.empty().iterator;
    _deliver(_Event(.error, null, error));
  }

  /// Lets go of the elements, whose end can lead to much more work.
  @override
  Future<void>? _cancelSource() {
    _elements = const Iterable<Never>.empty();
    _iterator = null;
    return null;
  }
}

Stream<T> _streamOfFutures<T>(Iterable<Future<T>> futures) {
  final controller = _SyncController<T>(null, null, null, null);
  var left = 1;
  void onDone() {
    if (--left == 0) controller.close();
  }

  for (final future in futures) {
    left++;
    _watch(
      future,
      (value) {
        if (!controller.isClosed) controller._send(_Event(.data, value, null));
        onDone();
      },
      (error) {
        controller._send(_Event(.error, null, error));
        onDone();
      },
    );
  }
  onDone();
  return controller.stream;
}

Stream<T> _periodicStream<T>(
  Duration period,
  T Function(int computationCount)? computation,
) {
  if (computation == null && null is! T) {
    throw ArgumentError.value(
      null,
      'computation',
      'A computation is needed for a type that has no null',
    );
  }
  final controller = _SyncController<T>(null, null, null, null);
  final watch = Stopwatch();
  var count = 0;
  late Timer timer;

  void send() {
    watch.reset();
    if (computation == null) return controller.add(null as T);
    final T value;
    try {
      value = computation(count++);
    } catch (error, stackTrace) {
      return controller.addError(error, stackTrace);
    }
    controller.add(value);
  }

  void start() => timer = Timer.periodic(period, (_) => send());

  controller
    ..onListen = () {
      watch.start();
      start();
    }
    ..onPause = () {
      timer.cancel();
      watch.stop();
    }
    ..onResume = () {
      watch.start();
      // The rest of the period that the pause cut.
      timer = Timer(period - watch.elapsed, () {
        start();
        send();
      });
    }
    ..onCancel = (() => timer.cancel()) as FutureOr<void> Function();
  return controller.stream;
}
