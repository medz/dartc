part of 'core.dart';

abstract interface class StackTrace {
  static const StackTrace empty = _StringStackTrace('');
  external StackTrace();
  factory StackTrace.fromString(String stackTraceString) = _StringStackTrace;
  external static StackTrace get current;
  String toString();
}

final class _StringStackTrace implements StackTrace {
  final String _text;

  const _StringStackTrace(this._text);

  String toString() => _text;
}
