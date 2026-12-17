// Finalizers, which the collector tells what is gone.
import 'dart:_heap/machine.dart'
    show addressOf, chargeExternal, watchNative, takeCollected;
import 'dart:_heap/objects.dart' show registerEvents;

@patch
class FinalizerBase {
  @patch
  static List<WeakReference<FinalizerBase>>? _isolateFinalizers;

  /// The entries whose values are gone, which are not handled yet.
  FinalizerEntry? _collected;

  @patch
  late Set<FinalizerEntry> _allEntries;

  @patch
  Expando<Set<FinalizerEntry>>? _detachments;

  @patch
  _setIsolate() {
    _finalization;
  }

  @patch
  FinalizerEntry? _exchangeEntriesCollectedWithNull() {
    final result = _collected;
    _collected = null;
    return result;
  }

  /// Does what is done for those.
  void handleCollected() {}
}

@patch
@pragma('dartc:weak', 'entries')
class FinalizerEntry {
  @pragma('dartc:weak', 'target')
  Object? _value;
  @pragma('dartc:weak', 'detach')
  Object? _detach;

  /// Whose entry this is.
  @pragma('dartc:weak', 'owner')
  FinalizerBase? finalizer;

  /// The function of C to call, or 0, and what it takes.
  @pragma('dartc:weak', 'callback')
  int function = 0;
  @pragma('dartc:weak', 'token')
  int argument = 0;
  @pragma('dartc:weak', 'charge')
  int _externalSize = 0;
  Object? _token;
  FinalizerEntry? _next;

  FinalizerEntry._(this._value, this._token, this._detach, this.finalizer);

  /// An entry without a finalizer that has [function] of C called with
  /// [argument] once [value] is gone, or at the end. The runtime keeps it.
  static FinalizerEntry native(
    Object value,
    Object? detach,
    int function,
    int argument,
  ) {
    final entry = FinalizerEntry._(value, null, detach, null)
      ..function = function
      ..argument = argument;
    watchNative(addressOf(entry));
    return entry;
  }

  @patch
  static FinalizerEntry allocate(
    Object value,
    Object? token,
    Object? detach,
    FinalizerBase finalizer,
  ) => FinalizerEntry._(value, token, detach, finalizer);

  @patch
  Object? get value => _value;

  @patch
  Object? get detach => _detach;

  @patch
  FinalizerEntry? get next => _next;

  @patch
  int get externalSize => _externalSize;

  @patch
  Object? get token => _token;

  @patch
  set token(Object? value) => _token = value;

  @patch
  void setExternalSize(int size) {
    chargeExternal(size - _externalSize);
    _externalSize = size;
  }
}

final class _Finalization implements EventSource {
  final List<FinalizerBase> _ready = [];

  bool get keepsAlive => false;

  int get happened {
    var entry = takeCollected() as FinalizerEntry?;
    while (entry != null) {
      final finalizer = entry.finalizer;
      if (finalizer != null) {
        entry._next = finalizer._collected;
        finalizer._collected = entry;
        if (!_ready.contains(finalizer)) _ready.add(finalizer);
      }
      entry = takeCollected() as FinalizerEntry?;
    }
    return _ready.length;
  }

  bool runOne() {
    if (_ready.isEmpty) return false;
    _ready.removeAt(0).handleCollected();
    return true;
  }

  void wait(int microseconds) {}

  void end() {}
}

final _Finalization _finalization = _registerFinalization();

_Finalization _registerFinalization() {
  final source = _Finalization();
  registerEvents(source);
  return source;
}
