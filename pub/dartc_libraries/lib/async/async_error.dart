part of 'async.dart';

/// An error with the trace of the stack where it happened.
final class AsyncError(final Object error, StackTrace? stackTrace)
    implements Error {
  @override
  final StackTrace stackTrace;
  this : stackTrace = stackTrace ?? defaultStackTrace(error);

  /// The trace that [error] carries, or an empty one.
  static StackTrace defaultStackTrace(Object error) =>
      error is Error ? error.stackTrace ?? StackTrace.empty : StackTrace.empty;

  @override
  String toString() => '$error';
}

/// The error that [zone] gives a future or stream for one that a program adds.
AsyncError _intercept(Zone zone, Object error, StackTrace? stackTrace) =>
    zone.errorCallback(error, stackTrace) ?? AsyncError(error, stackTrace);

final class DeferredLoadException(final String _message) implements Exception {
  @override
  String toString() => "DeferredLoadException: '$_message'";
}
