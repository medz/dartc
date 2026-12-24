part of 'async.dart';

/// The state of a deferred import, whose library is part of the program. The
/// compiler makes it.
// ignore: unused_element
final class _DeferredImport(final String _prefix) {
  var _isLoaded = false;

  /// Executes the import later.
  Future<void> loadLibrary() => .microtask(() {
    _isLoaded = true;
  });

  void check() {
    if (!_isLoaded) throw _NotLoaded(_prefix);
  }
}

/// The state of a deferred import whose library is in modules of the program.
/// The compiler makes it.
// ignore: unused_element
final class _FeatureImport(final String _prefix, final int _feature) {
  var _isLoaded = false;

  /// Executes the import later. A module can be missing, and then a later
  /// call looks for it again.
  Future<void> loadLibrary() => .microtask(() {
    if (_isLoaded) return;
    if (loadFeature(_feature) case final fault?) {
      throw DeferredLoadException(fault);
    }
    _isLoaded = true;
  });

  void check() {
    if (!_isLoaded) throw _NotLoaded(_prefix);
  }
}

final class _NotLoaded(final String _prefix)
    extends Error
    implements NoSuchMethodError {
  @override
  String toString() => 'The deferred library $_prefix is not loaded';
}
