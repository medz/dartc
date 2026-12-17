// What the collector clears when objects are gone.

@patch
@pragma('dartc:weak', 'properties')
class _WeakProperty {
  @patch
  @pragma('dartc:weak', 'key')
  var key;
  @patch
  @pragma('dartc:weak', 'value')
  var value;
}

@patch
@pragma('dartc:weak', 'references')
class _WeakReference<T> {
  @patch
  @pragma('dartc:weak', 'target')
  T? target;

  @patch
  set _target(T? value) {
    target = value;
  }
}

@patch
class _FinalizerImpl<T> {
  @patch
  late void Function(T) _callback;

  void handleCollected() => _runFinalizers();
}

@patch
class StackTrace {
  @patch
  static StackTrace get current => _traceHere();
}

/// Rebuilds the table after an isolate copied its keys to new addresses.
void _rehashExpando(Expando<dynamic> expando) => expando._rehash();
