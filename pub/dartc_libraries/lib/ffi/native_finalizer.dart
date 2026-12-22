part of 'ffi.dart';

/// Marks a value that stays alive until the end of the scope of its variable.
@pragma('vm:isolate-unsendable')
abstract interface class Finalizable {
  factory _() => throw UnsupportedError('No instance');
}

typedef NativeFinalizerFunction =
    NativeFunction<Void Function(Pointer<Void> token)>;

@pragma('vm:isolate-unsendable')
abstract final class NativeFinalizer {
  factory(Pointer<NativeFinalizerFunction> callback) = _NativeFinalizer;

  Pointer<NativeFinalizerFunction> get callback;

  void attach(
    Finalizable value,
    Pointer<Void> token, {
    Object? detach,
    int? externalSize,
  });

  void detach(Object detach);
}

final class _NativeFinalizer(
  @override final Pointer<NativeFinalizerFunction> callback,
) implements NativeFinalizer {
  /// What was attached with each key.
  final _attached = Expando<List<Release>>();

  @override
  void attach(
    Finalizable value,
    Pointer<Void> token, {
    Object? detach,
    int? externalSize,
  }) {
    final size = externalSize ?? 0;
    if (size < 0) throw RangeError.range(size, 0, null, 'externalSize');
    final release = Release(value, callback.address, token.address, size);
    if (detach != null) (_attached[detach] ??= []).add(release);
  }

  @override
  void detach(Object detach) {
    final attached = _attached[detach];
    if (attached == null) return;
    for (final release in attached) {
      release.cancel();
    }
    _attached[detach] = null;
  }
}
