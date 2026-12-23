part of 'io.dart';

/// Base class for all exceptions of this library.
abstract class IOException() implements Exception {
  @override
  String toString() => 'IOException';
}

/// An error that the operating system tells.
class const OSError([
  /// What the system says about it, or an empty text.
  final String message = '',

  /// The number of the error, or [noErrorCode].
  final int errorCode = noErrorCode,
]) implements Exception {
  static const int noErrorCode = -1;

  @override
  String toString() => _describe('OS Error', message, null, errorCode);
}

/// [name] with the parts that are known, like `Name: message, path = 'p'`.
String _describe(
  String name,
  String message,
  String? path, [
  int errorCode = OSError.noErrorCode,
]) {
  final parts = [
    if (message.isNotEmpty) message,
    if (path != null && path.isNotEmpty) "path = '$path'",
    if (errorCode != OSError.noErrorCode) 'errno = $errorCode',
  ];
  return parts.isEmpty ? name : '$name: ${parts.join(', ')}';
}

OSError _osError(int code) => OSError(errorMessage(code), code);

/// An operation on a file or directory failed.
class const FileSystemException([
  final String message = '',

  /// The path of what it failed for, if there is one.
  final String? path = '',

  /// What the system says, if it is the cause.
  final OSError? osError,
]) implements IOException {
  String get _name => 'FileSystemException';

  @override
  String toString() {
    final text = _describe(_name, message, path);
    return osError == null ? text : '$text ($osError)';
  }
}

/// The rights for an operation on a file or directory are missing.
class const PathAccessException(
  String path,
  OSError osError, [
  String message = '',
]) extends FileSystemException {
  this : super(message, path, osError);

  @override
  String get _name => 'PathAccessException';
}

/// An operation needs a path at which nothing exists.
class const PathExistsException(
  String path,
  OSError osError, [
  String message = '',
]) extends FileSystemException {
  this : super(message, path, osError);

  @override
  String get _name => 'PathExistsException';
}

/// Nothing exists at a path.
class const PathNotFoundException(
  String path,
  OSError osError, [
  String message = '',
]) extends FileSystemException {
  this : super(message, path, osError);

  @override
  String get _name => 'PathNotFoundException';
}

/// The result of a call of the system, which failed for [path] if negative.
int _checked(int result, String message, String path) =>
    result < 0 ? throw _failure(-result, message, path) : result;

FileSystemException _failure(int code, String message, String path) {
  final error = _osError(code);
  if (code == ErrorCode.notPermitted || code == ErrorCode.noAccess) {
    return PathAccessException(path, error, message);
  }
  if (code == ErrorCode.exists) {
    return PathExistsException(path, error, message);
  }
  return code == ErrorCode.noFile
      ? PathNotFoundException(path, error, message)
      : FileSystemException(message, path, error);
}

/// Runs [operation] in an event of its own, since the system calls for files do
/// not wait for others.
Future<T> _later<T>(T Function() operation) => Future(operation);

/// The low eight bits of each number from [start] to [end].
Uint8List _bytesFrom(List<int> data, int start, int end) => data is Uint8List
    ? Uint8List.sublistView(data, start, end)
    : (Uint8List(end - start)..setRange(0, end - start, data, start));

/// What [bytes] looks like to the system, with the place of the first byte.
(Bytes, int) _memoryOf(Uint8List bytes) =>
    (bytesOf(bytes), bytes.offsetInBytes);

/// The text of the first [length] of [bytes].
String _textOf((Bytes, int) text) => textOf(text.$1, 0, text.$2);

/// [bytes] with a zero at the end, for the system.
Bytes _toCString(Uint8List bytes) {
  if (bytes.contains(0)) {
    throw ArgumentError.value(bytes, 'rawPath', 'Contains a zero');
  }
  final (memory, start) = _memoryOf(bytes);
  return Bytes(bytes.length + 1)..copy(0, memory, start, bytes.length);
}
