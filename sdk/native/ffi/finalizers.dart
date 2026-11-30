// Functions of C that are called when objects are gone, or the isolate ends.
// The runtime keeps the entries and calls the functions, without events.
import 'dart:_heap/objects.dart' show usesNativeFinalizers;
import 'dart:_internal' show FinalizerEntry, reachabilityFence;

@patch
final class _NativeFinalizer {
  @patch
  late Pointer<NativeFinalizerFunction> _callback;

  /// The entries that each object detaches.
  Expando<_Detachable>? _entriesOf;

  @patch
  _NativeFinalizer(Pointer<NativeFinalizerFunction> callback) {
    _callback = callback;
  }

  @patch
  void attach(
    Object value,
    Pointer<Void> token, {
    Object? detach,
    int? externalSize,
  }) {
    externalSize ??= 0;
    RangeError.checkNotNegative(externalSize, 'externalSize');
    if (detach == null) {
      _attachNative(value, _callback, token, externalSize);
      return;
    }
    checkValidWeakTarget(detach, 'detach');
    final entries = _entriesOf ??= Expando();
    (entries[detach] ??= _Detachable()).add(
      _attachNative(value, _callback, token, externalSize, detach),
    );
  }

  @patch
  void detach(Object detach) {
    for (final entry in _entriesOf?[detach]?.entries ?? const []) {
      entry
        ..function = 0
        ..setExternalSize(0);
    }
    _entriesOf?[detach] = null;
  }
}

/// The entries that one object detaches. Those whose functions were called go
/// as others come, so that there are at most twice as many as are waiting.
final class _Detachable {
  final entries = <FinalizerEntry>[];
  var _sweepAt = 1;

  void add(FinalizerEntry entry) {
    if (entries.length >= _sweepAt) {
      entries.removeWhere((entry) => entry.function == 0);
      _sweepAt = 2 * entries.length;
    }
    entries.add(entry);
  }
}

/// Has [callback] called with [token] once [value] is gone, or at the end.
FinalizerEntry _attachNative(
  Object value,
  Pointer<NativeFinalizerFunction> callback,
  Pointer<Void> token,
  int externalSize, [
  Object? detach,
]) {
  usesNativeFinalizers();
  final entry = FinalizerEntry.native(
    value,
    detach,
    callback._address,
    token._address,
  );
  if (externalSize > 0) entry.setExternalSize(externalSize);
  // The value is weak in the entry, and has to stay until it is complete.
  reachabilityFence(value);
  return entry;
}

@patch
void _attachAsTypedListFinalizer(
  Pointer<NativeFinalizerFunction> callback,
  Object typedList,
  Pointer pointer,
  int? externalSize,
) => _attachNative(typedList, callback, pointer.cast(), externalSize ?? 0);
