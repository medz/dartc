part of 'internal.dart';

/// An isolate could not be started.
class IsolateSpawnException(final String message) implements Exception {
  @override
  String toString() => 'IsolateSpawnException: $message';
}

/// An error of another isolate, of which only the texts are known here.
final class RemoteError(final String _description, String stackDescription)
    implements Error {
  @override
  final StackTrace stackTrace = StackTrace.fromString(stackDescription);

  @override
  String toString() => _description;
}
