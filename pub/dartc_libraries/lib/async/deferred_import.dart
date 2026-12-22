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

final class _NotLoaded(final String _prefix)
    extends Error
    implements NoSuchMethodError {
  @override
  String toString() => 'The deferred library $_prefix is not loaded';
}
