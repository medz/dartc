part of 'async.dart';

/// A sequence of events that come in their own time.
abstract mixin class const Stream<T>() {
  const factory empty({bool broadcast}) = _EmptyStream<T>.orBroadcast;

  factory value(T value) =>
      (_Controller<T>(null, null, null, null)
            ..add(value)
            ..close())
          .stream;

  factory error(Object error, [StackTrace? stackTrace]) =>
      (_Controller<T>(null, null, null, null)
            ..addError(error, stackTrace)
            ..close())
          .stream;

  factory fromFuture(Future<T> future) => _streamOfFutures([future]);

  factory fromFutures(Iterable<Future<T>> futures) => _streamOfFutures(futures);

  factory fromIterable(Iterable<T> elements) => _IterableStream(elements);

  factory multi(
    void Function(MultiStreamController<T>) onListen, {
    bool isBroadcast = false,
  }) => _MultiStream(onListen, isBroadcast);

  factory periodic(
    Duration period, [
    T Function(int computationCount)? computation,
  ]) => _periodicStream(period, computation);

  factory eventTransformed(
    Stream<dynamic> source,
    EventSink<dynamic> Function(EventSink<T> sink) mapSink,
  ) => _DerivedStream(
    source,
    (onData, onError, onDone, cancelsOnError) =>
        _Piped(mapSink, onData, onError, onDone, cancelsOnError),
  );

  static Stream<T> castFrom<S, T>(Stream<S> source) =>
      _DerivedStream<S, T>(source, _Cast.new);

  bool get isBroadcast => false;

  Stream<T> asBroadcastStream({
    void Function(StreamSubscription<T> subscription)? onListen,
    void Function(StreamSubscription<T> subscription)? onCancel,
  }) {
    final zone = Zone._current;
    return _SharedStream(
      this,
      onListen == null ? null : zone.registerUnaryCallback(onListen),
      onCancel == null ? null : zone.registerUnaryCallback(onCancel),
    );
  }

  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  });

  Stream<T> where(bool Function(T event) test) => _DerivedStream<T, T>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _Where(test, onData, onError, onDone, cancelsOnError),
  );

  Stream<S> map<S>(S Function(T event) convert) => _DerivedStream<T, S>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _Map(convert, onData, onError, onDone, cancelsOnError),
  );

  Stream<E> asyncMap<E>(FutureOr<E> Function(T event) convert) => _derivedOnce(
    this,
    _DerivedStream<T, E>(
      this,
      (onData, onError, onDone, cancelsOnError) =>
          _AsyncMap(convert, onData, onError, onDone, cancelsOnError),
    ),
  );

  Stream<E> asyncExpand<E>(Stream<E>? Function(T event) convert) =>
      _derivedOnce(
        this,
        _DerivedStream<T, E>(
          this,
          (onData, onError, onDone, cancelsOnError) =>
              _AsyncExpand(convert, onData, onError, onDone, cancelsOnError),
        ),
      );

  Stream<T> handleError(
    Function onError, {
    bool Function(dynamic error)? test,
  }) {
    final handler = _registerErrorHandler(Zone._current, onError);
    return _DerivedStream<T, T>(
      this,
      (onData, onError, onDone, cancelsOnError) =>
          _HandleError(handler, test, onData, onError, onDone, cancelsOnError),
    );
  }

  Stream<S> expand<S>(Iterable<S> Function(T element) convert) =>
      _DerivedStream<T, S>(
        this,
        (onData, onError, onDone, cancelsOnError) =>
            _Expand(convert, onData, onError, onDone, cancelsOnError),
      );

  Stream<T> take(int count) => _DerivedStream<T, T>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _Take(count, onData, onError, onDone, cancelsOnError),
  );

  Stream<T> takeWhile(bool Function(T element) test) => _DerivedStream<T, T>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _TakeWhile(test, onData, onError, onDone, cancelsOnError),
  );

  Stream<T> skip(int count) {
    RangeError.checkNotNegative(count, 'count');
    return _DerivedStream<T, T>(
      this,
      (onData, onError, onDone, cancelsOnError) =>
          _Skip(count, onData, onError, onDone, cancelsOnError),
    );
  }

  Stream<T> skipWhile(bool Function(T element) test) => _DerivedStream<T, T>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _SkipWhile(test, onData, onError, onDone, cancelsOnError),
  );

  Stream<T> distinct([bool Function(T previous, T next)? equals]) =>
      _DerivedStream<T, T>(
        this,
        (onData, onError, onDone, cancelsOnError) =>
            _Distinct(equals, onData, onError, onDone, cancelsOnError),
      );

  Stream<T> timeout(
    Duration timeLimit, {
    void Function(EventSink<T> sink)? onTimeout,
  }) => _DerivedStream<T, T>(
    this,
    (onData, onError, onDone, cancelsOnError) =>
        _Timeout(timeLimit, onTimeout, onData, onError, onDone, cancelsOnError),
  );

  Future pipe(StreamConsumer<T> streamConsumer) => streamConsumer
      .addStream(this)
      .then((_) => streamConsumer.close() as FutureOr<dynamic>);

  Stream<S> transform<S>(StreamTransformer<T, S> streamTransformer) =>
      streamTransformer.bind(this);

  Stream<R> cast<R>() => Stream.castFrom<T, R>(this);

  /// Listens until [onData] calls what it gets with a result, or this is done
  /// and [onDone] gives one. The first error ends it as well.
  Future<R> _consume<R>(
    void Function(T value, void Function(R result) finish) onData,
    R Function() onDone,
  ) {
    final result = _Future<R>();
    late final StreamSubscription<T> subscription;
    void finish(R value) =>
        _afterCancel(subscription, () => result._finish(value));
    void fail(AsyncError error) =>
        _afterCancel(subscription, () => result._fail(error));
    subscription = listen(
      (value) {
        try {
          onData(value, finish);
        } catch (error, stackTrace) {
          fail(_intercept(Zone._current, error, stackTrace));
        }
      },
      onError: (Object error, StackTrace stackTrace) =>
          result._fail(AsyncError(error, stackTrace)),
      onDone: () {
        final R value;
        try {
          value = onDone();
        } catch (error, stackTrace) {
          return result._fail(_intercept(Zone._current, error, stackTrace));
        }
        result._finish(value);
      },
      cancelOnError: true,
    );
    return result;
  }

  Future<T> reduce(T Function(T previous, T element) combine) {
    T? result;
    var isEmpty = true;
    return _consume((value, _) {
      result = isEmpty ? value : combine(result as T, value);
      isEmpty = false;
    }, () => isEmpty ? throw _noElement() : result as T);
  }

  Future<S> fold<S>(S initialValue, S Function(S previous, T element) combine) {
    var result = initialValue;
    return _consume(
      (value, _) => result = combine(result, value),
      () => result,
    );
  }

  Future<String> join([String separator = '']) {
    final text = StringBuffer();
    var isFirst = true;
    return _consume((value, _) {
      if (!isFirst) text.write(separator);
      isFirst = false;
      text.write(value);
    }, text.toString);
  }

  Future<bool> contains(Object? needle) => any((value) => value == needle);

  Future<void> forEach(void Function(T element) action) =>
      _consume<void>((value, _) => action(value), () {});

  Future<bool> every(bool Function(T element) test) =>
      _consume((value, finish) {
        if (!test(value)) finish(false);
      }, () => true);

  Future<bool> any(bool Function(T element) test) => _consume((value, finish) {
    if (test(value)) finish(true);
  }, () => false);

  Future<int> get length {
    var count = 0;
    return _consume((_, _) => count++, () => count);
  }

  Future<bool> get isEmpty =>
      _consume((_, finish) => finish(false), () => true);

  Future<List<T>> toList() {
    final elements = <T>[];
    return _consume((value, _) => elements.add(value), () => elements);
  }

  Future<Set<T>> toSet() {
    final elements = <T>{};
    return _consume((value, _) => elements.add(value), () => elements);
  }

  Future<E> drain<E>([E? futureValue]) {
    final value = futureValue as E;
    return listen(null, cancelOnError: true).asFuture<E>(value);
  }

  Future<T> get first =>
      _consume((value, finish) => finish(value), () => throw _noElement());

  Future<T> get last => lastWhere((_) => true);

  Future<T> get single => singleWhere((_) => true);

  Future<T> firstWhere(bool Function(T element) test, {T Function()? orElse}) =>
      _consume((value, finish) {
        if (test(value)) finish(value);
      }, orElse ?? () => throw _noElement());

  Future<T> lastWhere(bool Function(T element) test, {T Function()? orElse}) {
    T? found;
    var isFound = false;
    return _consume((value, _) {
      if (!test(value)) return;
      found = value;
      isFound = true;
    }, () => isFound ? found as T : (orElse ?? () => throw _noElement())());
  }

  Future<T> singleWhere(bool Function(T element) test, {T Function()? orElse}) {
    T? found;
    var isFound = false;
    return _consume((value, _) {
      if (!test(value)) return;
      if (isFound) throw StateError('Too many elements');
      found = value;
      isFound = true;
    }, () => isFound ? found as T : (orElse ?? () => throw _noElement())());
  }

  Future<T> elementAt(int index) {
    RangeError.checkNotNegative(index, 'index');
    var at = 0;
    return _consume((value, finish) {
      if (at++ == index) finish(value);
    }, () => throw IndexError.withLength(index, at, indexable: this));
  }
}

StateError _noElement() => StateError('No element');
