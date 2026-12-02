// What `async` functions and generators are compiled to use.
import 'dart:_heap/machine.dart'
    show codeStart, frameAddress, load64, sourcePlaces;
import 'dart:_heap/objects.dart'
    show awaiterLinkOf, awaiterPlaceOf, isAwaiterLinked;
import 'dart:_internal' show tellAwaiters;

/// What a function does until it is left or ends, given what it waited for or
/// an exception.
typedef _Body = Object? Function(
  _SuspendState state,
  Object? value,
  Object? exception,
  StackTrace? stackTrace,
);

/// Makes a body that has not started.
typedef _Starter = _Body Function();

@patch
void _trySetStackTrace(Object error, StackTrace stackTrace) {
  if (error is! Error || error.stackTrace != null) return;
  // Only throwing sets it.
  try {
    Error.throwWithStackTrace(error, stackTrace);
  } catch (_) {}
}

@patch
_fatal(msg) => throw StateError('$msg');

@patch
class _SuspendState {
  Object? _data;
  void Function(dynamic)? _onValue;
  dynamic Function(Object, StackTrace)? _onError;
  _Body? _body;
  _Starter? _starter;

  /// Where its body waited last, as where that call returns to.
  int _awaitedAt = 0;

  @patch
  set _functionData(Object value) {
    _data = value;
  }

  @patch
  Object get _functionData => _data!;

  @patch
  set _thenCallback(void Function(dynamic)? value) {
    _onValue = value;
  }

  @patch
  void Function(dynamic)? get _thenCallback => _onValue;

  @patch
  set _errorCallback(dynamic Function(Object, StackTrace)? value) {
    _onError = value;
  }

  @patch
  dynamic Function(Object, StackTrace)? get _errorCallback => _onError;

  @patch
  Object? _await(Object? object) {
    if (_thenCallback == null) _createCallbacks();
    if (object is _Future) {
      if (object._isComplete) {
        _awaitCompletedFuture(object);
      } else {
        object._thenAwait<dynamic>(
          unsafeCast<dynamic Function(dynamic)>(_thenCallback),
          unsafeCast<dynamic Function(Object, StackTrace)>(_errorCallback),
        );
      }
    } else if (object is Future) {
      _awaitUserDefinedFuture(object);
    } else {
      _awaitNotFuture(object);
    }
    return _functionData;
  }

  @patch
  Object? _awaitWithTypeCheck<T>(Object? object) {
    if (object is Future<T>) return _await(object);
    if (_thenCallback == null) _createCallbacks();
    _awaitNotFuture(object);
    return _functionData;
  }

  void _createCallbacks() {
    _createAsyncCallbacks();
    // Zones may wrap the callback, which traces still find this through.
    final callback = _thenCallback!;
    if (sourcePlaces() != 0 && !isAwaiterLinked(callback)) {
      _links[callback] ??= (0, this);
    }
  }

  @patch
  Object? _resume(Object? value, Object? exception, StackTrace? stackTrace) {
    if (_data is _SyncStarIterator) {
      return _body!(this, value, exception, stackTrace);
    }
    return _resumeAsync(this, value, exception, stackTrace);
  }

  @patch
  _SuspendState _clone() => _SuspendState().._body = _starter!();

  @patch
  static Function _instantiateClosureWithFutureTypeArgument(
    dynamic Function<T>(T) closure,
    Future future,
  ) =>
      (dynamic value) => closure<dynamic>(value);
}

/// Goes on with the body of [state] after it waited. Traces of the stack end
/// here.
Object? _resumeAsync(
  _SuspendState state,
  Object? value,
  Object? exception,
  StackTrace? stackTrace,
) {
  final before = _running;
  _running = state;
  tellAwaiters ??= _awaitersOfRunning;
  try {
    return state._body!(state, value, exception, stackTrace);
  } catch (error, trace) {
    return _SuspendState._handleException(state, error, trace);
  } finally {
    _running = before;
  }
}

/// The state whose body goes on after it waited, if one does.
_SuspendState? _running;

/// Where the bodies and closures that wait for [_running] are, innermost
/// first.
///
/// Each step finds the next one through the listeners of a pending future.
/// Futures that wait for each other end the walk where it comes back.
List<int> _awaitersOfRunning() {
  final awaiters = <int>[];
  final seen = Set<Object?>.identity();
  for (
    var next = _awaiterOf(_running?._data);
    next != null && seen.add(next.$2);
    next = _awaiterOf(next.$2)
  ) {
    awaiters.add(next.$1);
  }
  return awaiters;
}

/// Where the body waited or the closure was made that waits for [value], and
/// what waits for that in turn.
///
/// The [value] is a closure, the state of a body, the controller of an `async*`
/// body, or a future or its completer, which the body or closure waits for or
/// completes. The closures that resume bodies are not told.
(int, Object?)? _awaiterOf(Object? value) {
  if (value is _SuspendState) return (value._awaitedAt, value._data);
  if (value is _AsyncStarStreamController) {
    return _awaiterOf(_consumerOf(value));
  }
  if (value is Function) {
    final link = isAwaiterLinked(value)
        ? (awaiterPlaceOf(value), awaiterLinkOf(value))
        : _links[value];
    return link?.$2 is _SuspendState ? _awaiterOf(link!.$2) : link;
  }
  final future = value is Completer ? value.future : value;
  if (future is! _Future) return null;
  var current = future;
  List<_FutureListener>? pending;
  // A future can come back among the results of its listeners.
  final seen = Set<_Future>.identity();
  while (true) {
    _FutureListener? listener = current._mayAddListener && seen.add(current)
        ? current._resultOrListeners
        : null;
    if (listener == null) {
      if (pending == null || pending.isEmpty) return null;
      listener = pending.removeLast();
    }
    if (_awaiterOf(listener.callback) case final link?) return link;
    if (listener._nextListener case final next?) (pending ??= []).add(next);
    current = listener.result;
  }
}

/// What takes the events of the stream of [controller], if it is listened to:
/// the future that an `await for` waits for, or the closure given the data.
Object? _consumerOf(_AsyncStarStreamController controller) {
  final inner = unsafeCast<_StreamController>(controller.controller);
  if (!inner.hasListener) return null;
  // Its handler takes the events of the stream, of any type.
  final subscription = unsafeCast<_ControllerSubscription<Never>>(
    inner._subscription,
  );
  return _iterators[subscription]?._stateData ?? subscription._onData;
}

/// What waits for the callbacks that zones wrap, which do not keep it.
final _links = Expando<(int, Object?)>();

/// The iterators of `await for` by their subscriptions, which only they call.
final _iterators = Expando<_StreamIterator>();

/// Where the code is that calls this, for traces, if they have places.
int _placeHere() => sourcePlaces() == 0 ? 0 : _awaitCallerPlace(frameAddress());

Future<T> _startAsync<T>(_Body body) {
  final future = _Future<T>();
  final state = _SuspendState()
    .._data = future
    .._body = body;
  try {
    body(state, null, null, null);
  } catch (error, trace) {
    _SuspendState._handleException(future, error, trace);
  }
  return future;
}

void _finishAsync(_SuspendState state, Object? value) {
  _SuspendState._returnAsync(state, value);
}

void _await(_SuspendState state, Object? value) {
  if (sourcePlaces() != 0) {
    state._awaitedAt = _awaitCallerPlace(frameAddress());
  }
  state._await(value);
}

void _awaitChecked<T>(_SuspendState state, Object? value) {
  if (sourcePlaces() != 0) {
    state._awaitedAt = _awaitCallerPlace(frameAddress());
  }
  state._awaitWithTypeCheck<T>(value);
}

Stream<T> _startAsyncStar<T>(_Body body) {
  final controller = _AsyncStarStreamController<T>();
  final state = _SuspendState()
    .._data = controller
    .._body = body;
  state._createAsyncStarCallback(controller);
  return controller.stream;
}

_AsyncStarStreamController _controllerOf(_SuspendState state) =>
    unsafeCast<_AsyncStarStreamController>(state._data);

void _finishAsyncStar(_SuspendState state) {
  _SuspendState._returnAsyncStar(state, null);
}

/// Adds [value] to the stream. Returns whether to end.
bool _yieldAsyncStar(_SuspendState state, Object? value) =>
    _controllerOf(state).add(value);

bool _yieldAllAsyncStar(_SuspendState state, Object? stream) =>
    _controllerOf(state).addStream(unsafeCast<Stream>(stream));

Iterable<T> _startSyncStar<T>(_Starter starter) =>
    _SyncStarIterable<T>()
      .._stateAtStart = (_SuspendState().._starter = starter);

_SyncStarIterator _iteratorOf(_SuspendState state) =>
    unsafeCast<_SyncStarIterator>(state._data);

void _yieldSyncStar(_SuspendState state, Object? value) {
  _iteratorOf(state)._current = value;
}

void _yieldAllSyncStar(_SuspendState state, Object? iterable) {
  _iteratorOf(state)._yieldStarIterable = unsafeCast<Iterable>(iterable);
}

// What `await for` uses.

_StreamIterator<T> _iterateStream<T>(Stream<T> stream) =>
    _StreamIterator<T>(stream);

Object _moveStream(_StreamIterator iterator) {
  final moved = iterator.moveNext();
  if (sourcePlaces() != 0) {
    if (iterator._subscription case final subscription?) {
      _iterators[subscription] = iterator;
    }
  }
  return moved;
}

Object? _currentOfStream(_StreamIterator iterator) => iterator.current;

bool _isStreamOpen(_StreamIterator iterator) => iterator._subscription != null;

Object _cancelStream(_StreamIterator iterator) => iterator.cancel();

/// The caller where this suspension or resumption occurred.
int _awaitCallerPlace(int frame) => load64(frame + 8) - codeStart();
