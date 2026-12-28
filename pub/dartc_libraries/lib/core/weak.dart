part of 'core.dart';

/// Returns [object] unless equal values of its type cannot be told apart.
Object _requireIdentity(Object object, String name) => switch (object) {
  num() ||
  String() ||
  bool() ||
  Record() ||
  ForeignObject() => throw ArgumentError.value(
    object,
    name,
    'Another object can stand for the same value',
  ),
  _ => object,
};

/// Whether [object] is who it is by its bits. A field holds only those, so any
/// object with them is the same one, and none is ever the last. As with a
/// constant, what is kept for it stays.
bool _isLanes(Object object) =>
    object is Float32x4 || object is Int32x4 || object is Float64x2;

final class Expando<T extends Object> {
  final String? name;
  final _Properties<T> _properties = _Properties();

  Expando([this.name]);

  String toString() => name == null ? 'Expando' : 'Expando($name)';

  T? operator [](Object object) =>
      _properties[_requireIdentity(object, 'object')];

  void operator []=(Object object, T? value) =>
      _properties[_requireIdentity(object, 'object')] = value;
}

/// Lanes that are keys, and those before them.
final class _KeptLanes(final Object lanes, final _KeptLanes? previous);

/// A hash table with the identity of the objects. An entry whose object is
/// dead or whose value was removed goes when the table is rebuilt.
final class _Properties<T extends Object>() implements Rehashed {
  /// A power of two of slots, at most half of which are taken.
  Storage<Ephemeron<Object, T>?> _entries = Storage(8);
  int _taken = 0;

  /// The keys that nothing else has to keep.
  _KeptLanes? _kept;

  /// The slot that has [object] or, if none has, the one where it belongs.
  static int _slotOf<T extends Object>(
    Storage<Ephemeron<Object, T>?> entries,
    Object object,
  ) {
    // No number and no record is a key, so an object is one word but for lanes.
    final last = entries.length - 1, word = wordOf(object);
    final hash = switch (object) {
      Float32x4() => object.hashCode,
      Int32x4() => object.hashCode,
      Float64x2() => object.hashCode,
      _ => identityHash(object),
    };
    var at = hash * 0x9e3779b97f4a7c15 >>> 32 & last;
    while (true) {
      final entry = entries[at];
      if (entry == null || wordOf(entry.key) == word) return at;
      if (_isLanes(object) && identical(entry.key, object)) return at;
      at = at + 1 & last;
    }
  }

  T? operator [](Object object) => _entries[_slotOf(_entries, object)]?.value;

  void operator []=(Object object, T? value) {
    final at = _slotOf(_entries, object);
    final entry = _entries[at];
    if (entry != null) {
      entry.value = value;
    } else if (value != null) {
      _entries[at] = Ephemeron(object, value);
      if (_isLanes(object)) _kept = _KeptLanes(object, _kept);
      if (2 * ++_taken > _entries.length) _rebuild();
    }
  }

  void enterAgain() => _rebuild();

  void _rebuild() {
    var live = 0;
    for (var i = 0; i < _entries.length; i++) {
      if (_entries[i]?.value != null) live++;
    }
    var length = 8;
    while (length < 4 * live) {
      length *= 2;
    }
    final entries = Storage<Ephemeron<Object, T>?>(length);
    _taken = 0;
    // Those of before keep the keys until all of these are made.
    _KeptLanes? kept;
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i], object = entry?.key;
      if (object == null || entry!.value == null) continue;
      entries[_slotOf(entries, object)] = entry;
      _taken++;
      if (_isLanes(object)) kept = _KeptLanes(object, kept);
    }
    _kept = kept;
    _entries = entries;
  }
}

abstract final class WeakReference<T extends Object> {
  factory WeakReference(T target) =>
      _isLanes(target) ? _LanesReference(target) : _WeakReference(target);

  T? get target;
}

final class _WeakReference<T extends Object> implements WeakReference<T> {
  final WeakSlot<T> _slot;

  _WeakReference(T target)
    : _slot = WeakSlot(_requireIdentity(target, 'target') as T);

  T? get target => _slot.target;
}

/// A reference to lanes, which never die.
final class _LanesReference<T extends Object>(final T target)
    implements WeakReference<T>;

@pragma('vm:isolate-unsendable')
abstract final class Finalizer<T> {
  factory Finalizer(void Function(T) callback) = _Finalizer<T>;

  void attach(Object value, T finalizationToken, {Object? detach});
  void detach(Object detach);
}

final class _Finalizer<T> implements Finalizer<T> {
  /// Every finalizer that the program may still use.
  static List<WeakSlot<_Finalizer<Object?>>> _all = [];

  final void Function(T) _callback;
  List<_Attachment<T>> _attachments = [];
  int _detached = 0;

  /// The last attachment with each key.
  final Expando<_Attachment<T>> _byKey = Expando();

  _Finalizer(void Function(T) callback)
    : _callback = Zone.current.bindUnaryCallbackGuarded(callback) {
    _all.add(WeakSlot(this));
    afterCollection = _finishAll;
  }

  void attach(Object value, T finalizationToken, {Object? detach}) {
    // Lanes never die, but the key has to be one nevertheless.
    if (_isLanes(value)) {
      if (detach != null) _requireIdentity(detach, 'detach');
      return;
    }
    _requireIdentity(value, 'value');
    final attachment = _Attachment<T>(
      WeakSlot(value),
      finalizationToken,
      detach == null ? null : _byKey[detach],
    );
    if (detach != null) _byKey[detach] = attachment;
    _attachments.add(attachment);
  }

  void detach(Object detach) {
    for (var one = _byKey[detach]; one != null; one = one.previous) {
      if (one.isActive) _detached++;
      one.release();
    }
    _byKey[detach] = null;
    // Removing them together keeps a detachment constant.
    if (2 * _detached > _attachments.length) {
      _attachments.removeWhere((one) => !one.isActive);
      _detached = 0;
    }
  }

  static void _finishAll() {
    final live = [
      for (final slot in _all)
        if (slot.target case final finalizer?) (slot, finalizer),
    ];
    _all = [for (final (slot, _) in live) slot];
    for (final (_, finalizer) in live) {
      finalizer._finish();
    }
  }

  /// Calls back for each dead value. Every call is an event of its own.
  void _finish() {
    final live = <_Attachment<T>>[];
    final dead = <_Attachment<T>>[];
    for (final one in _attachments) {
      if (one.isActive) (one.isDead ? dead : live).add(one);
    }
    _attachments = live;
    _detached = 0;
    for (final one in dead) {
      // A call before this one may have detached it.
      if (!one.isActive) continue;
      final token = one.token as T;
      one.release();
      _callback(token);
      runTasks();
    }
  }
}

final class _Attachment<T> {
  WeakSlot<Object>? _value;
  T? token;

  /// The attachment before this one with the same key.
  final _Attachment<T>? previous;

  _Attachment(this._value, this.token, this.previous);

  bool get isActive => _value != null;
  bool get isDead => _value?.target == null;

  void release() {
    _value = null;
    token = null;
  }
}
